package hub_test

import (
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 202 section 8 (SPL-7156): GET /v1/view/search takes the reading
// language as ?locale=, and a document hit names the language of the text
// that matched.
//
// RED CONTROLS (commit body): without WithDocSearchLang in handleSearch the
// hit in both languages is the source's; without lang in docSection no hit
// names a language; without the refusal ?locale=xx answers 200.
//
//	go test ./internal/hub -run SearchDocsLang -v   (SPOOL_TEST_PG_DSN)

func TestSearchDocsLang(t *testing.T) {
	r := newTrRig(t)
	source := dtList(r.want(t, r.editor, 200, http.MethodGet, "/"+r.src+"/children", nil), "items")[0]
	id := r.draft(t)
	fi := dtList(r.want(t, r.agent, 200, http.MethodGet, "/"+id+"/children", nil), "items")[0]
	r.want(t, r.agent, 200, http.MethodPatch, "/"+id+"/items/"+dtStr(fi, "id"),
		map[string]any{"field": "body", "value": "hello suomeksi", "rev": dtNum(fi, "rev")})

	// check: q as v finds the source's section once, in lang; "" = no hit.
	check := func(name string, v docLockViewer, q, extra, lang string) {
		t.Helper()
		code, _, res, _ := searchGet(t, r.e, r.tid, q, extra, memberHeader, v.hum)
		if code != http.StatusOK {
			t.Fatalf("%s: %d", name, code)
		}
		got := res.Groups["docs"].Results
		if lang == "" {
			if len(got) != 0 {
				t.Fatalf("%s: %v, want no hit", name, got)
			}
			return
		}
		if len(got) != 1 || got[0]["lang"] != lang || got[0]["doc_id"] != r.src || got[0]["item_id"] != dtStr(source, "id") {
			t.Fatalf("%s: %v, want one hit in %s on section %s of %s", name, got, lang, dtStr(source, "id"), r.src)
		}
	}
	check("a draft's own word, a reader", r.reader, "suomeksi", "&locale=fi", "")
	check("a word in both, a draft, a reader", r.reader, "hello", "&locale=fi", "en")
	check("a word in both, a draft, an editor", r.editor, "hello", "&locale=fi", "fi")
	r.publish(t, id)
	check("a word in both, fi", r.reader, "hello", "&locale=fi", "fi")
	check("a word in both, fi-FI", r.reader, "type:doc hello", "&locale=fi-FI", "fi")
	check("a word in both, no locale", r.reader, "hello", "", "en")
	check("a word in both, on but not translated", r.reader, "hello", "&locale=sv", "en")
	check("a Finnish word, no locale", r.reader, "suomeksi", "", "fi")
	check("no document hit", r.reader, "nosuchword", "&locale=fi", "")
	if code, _, _, raw := searchGet(t, r.e, r.tid, "hello", "&locale=xx", memberHeader, r.reader.hum); code != http.StatusBadRequest || raw["error"] != "bad_locale" {
		t.Fatalf("a bad code: %d %v, want 400 bad_locale", code, raw)
	}

	r.sql(t, `UPDATE tenants SET doc_locales = '{sv}' WHERE tenant_id = $1`, r.tid)
	check("fi turned off", r.reader, "hello", "&locale=fi", "en")
	check("fi turned off, its own word", r.reader, "suomeksi", "&locale=fi", "")
	r.sql(t, `UPDATE tenants SET doc_locales = '{}' WHERE tenant_id = $1`, r.tid)
	check("no language on", r.reader, "hello", "&locale=fi", "en")
}

// On the memory store, which keeps no Qto documents: a language changes
// nothing, and a bad code is refused whatever the search asks for.
func TestSearchDocsLangMemory(t *testing.T) {
	mem := store.NewMemory()
	e := rbacEnv(t, func(o *hub.Options) { o.Store = mem })
	e.st = mem
	tid, _ := e.tenant()
	hum := seat(t, e, tid, rbac.Visitor)
	code, _, res, _ := searchGet(t, e, tid, "hello", "&locale=fi", memberHeader, hum)
	if docs := res.Groups["docs"].Results; code != http.StatusOK || len(docs) != 0 {
		t.Fatalf("fi: %d %v, want 200 and no document", code, docs)
	}
	for _, q := range []string{"hello", "type:doc hello", "type:message hello"} {
		if code, _, _, raw := searchGet(t, e, tid, q, "&locale=xx", memberHeader, hum); code != http.StatusBadRequest || raw["error"] != "bad_locale" {
			t.Fatalf("%q in xx: %d %v, want 400 bad_locale", q, code, raw)
		}
	}
}
