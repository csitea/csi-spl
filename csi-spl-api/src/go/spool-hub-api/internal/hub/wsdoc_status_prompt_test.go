package hub_test

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

const statusPromptAPI = "/v1/workspace/doctree/status-prompt"

// seedPromptDoc creates a status-check prompt doc in tid, working identically
// on both store.Memory and store.Postgres (SPL-7642). If restricted != "",
// the document is locked to that human id.
func seedPromptDoc(t *testing.T, e *env, tid, actor, restricted, title, heading, body string, codeSrc string) (string, int64) {
	t.Helper()
	ctx := context.Background()
	if restricted != "" {
		ctx = store.WithHuman(ctx, restricted)
	}
	if pg, ok := e.st.(*store.Postgres); ok {
		var docID, rootID string
		var err error
		if restricted != "" {
			docID, rootID, err = pg.DocCreateRestricted(ctx, tid, "", title, "", actor)
		} else {
			docID, rootID, err = pg.DocCreateIn(ctx, tid, "", title, "", actor)
		}
		if err != nil {
			t.Fatalf("DocCreate(%s): %v", tid, err)
		}
		t.Cleanup(func() {
			_, _ = pg.DocDelete(ctx, tid, docID, 0)
		})
		rev := int64(1)
		if heading != "" || body != "" || codeSrc != "" {
			attrs := ""
			if codeSrc != "" {
				raw, _ := json.Marshal(map[string]any{"kind": "code", "lang": "text", "src": codeSrc})
				attrs = string(raw)
			}
			res, err := pg.DocItemAdd(ctx, tid, store.DocItemAddReq{
				DocID: docID, Rev: rev, Anchor: rootID, Where: store.DocChild, Title: heading, Body: body, Attrs: attrs, Actor: actor,
			})
			if err != nil {
				t.Fatalf("DocItemAdd(%s): %v", tid, err)
			}
			rev = res.Rev
		}
		return docID, rev
	}
	mem := e.st.(*store.Memory)
	docID := newTenantID("doc-")
	rootID := newTenantID("rt-")
	items := []store.DocItem{{ID: rootID, ParentID: "", Ord: 1, Depth: 0, Rev: 1}}
	rev := int64(1)
	if heading != "" || body != "" || codeSrc != "" {
		attrs := json.RawMessage("{}")
		if codeSrc != "" {
			attrs, _ = json.Marshal(map[string]any{"kind": "code", "lang": "text", "src": codeSrc})
		}
		items = append(items, store.DocItem{
			ID: newTenantID("it-"), ParentID: rootID, Ord: 1, Outline: "1", Depth: 1,
			Title: heading, Body: body, Attrs: attrs, Rev: 1,
		})
		rev = 2
	}
	mem.SeedPromptDoc(tid, store.DocHead{
		ID: docID, Title: title, Rev: rev, Items: len(items), RootID: rootID, Restricted: restricted,
	}, items)
	return docID, rev
}

type statusPromptFixture struct {
	e                                       *env
	op, ws, other, demo                     string
	opDev, wsDev, wsDev2, otherDev          string
	demoVisitor, demoOutside, demoDeveloper string
}

func statusPromptEnv(t *testing.T) statusPromptFixture {
	t.Helper()
	op, ws, other, demo := newTenantID("op"), newTenantID("ws"), newTenantID("ot"), newTenantID("dm")
	e := rbacEnv(t, func(o *hub.Options) {
		o.OperatorTenant = op
		o.DemoWorkspace = demo
	})
	for _, id := range []string{op, ws, other, demo} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: id, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	if pg, ok := e.st.(*store.Postgres); ok {
		// Undo the claim at cleanup: the PG test DB is shared, and a leaked
		// is_operator row turns later tests' admins into non-operator admins.
		unflagOperator(t, e)
		// Ensure tenants.is_operator points at op for this test's DB.
		if _, err := pg.ClaimOperatorTenant(context.Background(), op); err != nil {
			t.Fatalf("ClaimOperatorTenant: %v", err)
		}
		// If another test already claimed a different operator row in the shared PG DB,
		// read whichever operator tenant is active so our test seeds into it.
		if cur, err := pg.OperatorTenant(context.Background()); err == nil && cur != "" && cur != op {
			op = cur
		}
	}
	return statusPromptFixture{
		e:             e,
		op:            op,
		ws:            ws,
		other:         other,
		demo:          demo,
		opDev:         seat(t, e, op, rbac.Developer),
		wsDev:         seat(t, e, ws, rbac.Developer),
		wsDev2:        seat(t, e, ws, rbac.Developer),
		otherDev:      seat(t, e, other, rbac.Developer),
		demoVisitor:   seat(t, e, demo, rbac.DemoUser),
		demoOutside:   seat(t, e, ws, rbac.DemoUser),
		demoDeveloper: seat(t, e, demo, rbac.Developer),
	}
}

func assertDemoBuiltInOnly(t *testing.T, f statusPromptFixture, label string) {
	t.Helper()
	code, out := call(t, f.e, f.demo, http.MethodGet, statusPromptAPI, f.demoVisitor, nil)
	if code != http.StatusOK || dtStr(out, "source") != "built-in" || dtStr(out, "doc") != "" || dtStr(out, "text") != hub.StatusPromptDefaultText {
		t.Fatalf("demo visitor (%s): %d %v, want 200 built-in (never operator copy)", label, code, out)
	}
	if code, _ := call(t, f.e, f.ws, http.MethodGet, statusPromptAPI, f.demoOutside, nil); code != http.StatusForbidden {
		t.Fatalf("demo visitor outside demo workspace (%s): %d, want 403", label, code)
	}
}

// TestStatusPromptResolution exercises GET /v1/workspace/doctree/status-prompt
// on both store.Memory and store.Postgres: built-in fallback, operator
// workspace fallback, demo workspace isolation (never reads operator copy),
// own workspace wins, two copies refused, empty own doc refused, RLS /
// human_lock isolation, and read-only behaviour.
func TestStatusPromptResolution(t *testing.T) {
	f := statusPromptEnv(t)
	e, op, ws, other := f.e, f.op, f.ws, f.other
	opDev, wsDev, wsDev2, otherDev := f.opDev, f.wsDev, f.wsDev2, f.otherDev

	// No status prompt doc in ws or op -> built-in default.
	code0, out0 := call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev, nil)
	if code0 != http.StatusOK || dtStr(out0, "source") != "built-in" || dtStr(out0, "doc") != "" || dtStr(out0, "text") != hub.StatusPromptDefaultText {
		t.Fatalf("no doc anywhere: %d %v, want 200 built-in", code0, out0)
	}

	// Unauthenticated caller is refused before reaching the store.
	if code, _ := call(t, e, ws, http.MethodGet, statusPromptAPI, "", nil); code != http.StatusForbidden && code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated: %d, want 401/403", code)
	}

	// Another non-operator workspace's doc is NEVER visible to ws (RLS isolation).
	seedPromptDoc(t, e, other, otherDev, "", store.StatusPromptDocTitle, "Other", "Secret prompt of other workspace.\n", "")
	code, out := call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev, nil)
	if code != http.StatusOK || dtStr(out, "source") != "built-in" || strings.Contains(dtStr(out, "text"), "Secret prompt") {
		t.Fatalf("RLS leak from other workspace: %d %v", code, out)
	}

	// A locked doc in the operator workspace is NEVER returned as fallback.
	seedPromptDoc(t, e, op, opDev, opDev, store.StatusPromptDocTitle, "Locked", "Private operator draft.\n", "")
	code, out = call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev, nil)
	if code != http.StatusOK || dtStr(out, "source") != "built-in" || strings.Contains(dtStr(out, "text"), "Private operator draft") {
		t.Fatalf("locked operator doc leaked: %d %v", code, out)
	}

	// One unlocked doc in the operator workspace -> ws gets it as source "operator".
	opDoc, opRev := seedPromptDoc(t, e, op, opDev, "", store.StatusPromptDocTitle, "Checklist", "Check operator status.\n", "echo ok")
	code, out = call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev, nil)
	if code != http.StatusOK || dtStr(out, "source") != "operator" || dtStr(out, "doc") != opDoc || dtNum(out, "rev") != opRev {
		t.Fatalf("operator fallback: %d %v, want 200 operator doc=%s rev=%d", code, out, opDoc, opRev)
	}
	if text := dtStr(out, "text"); !strings.Contains(text, "Check operator status.") || !strings.Contains(text, "```text\necho ok\n```") {
		t.Fatalf("operator fallback text = %q", text)
	}

	// W1: a demo visitor in the demo workspace NEVER reads the operator workspace's copy
	// (built-in only when the demo workspace has no copy of its own).
	assertDemoBuiltInOnly(t, f, "1 operator doc")

	// Read-only check: ws still has 0 docs of its own.
	if st, ok := e.st.(store.StatusPromptStore); ok {
		if _, _, n, err := st.DocPromptByTitle(context.Background(), ws, store.StatusPromptDocTitle); err != nil || n != 0 {
			t.Fatalf("endpoint wrote to ws: n=%d err=%v", n, err)
		}
	}

	// Locked doc in ws owned by wsDev: wsDev sees own doc ("workspace"), wsDev2
	// does NOT see wsDev's locked doc and still falls back to operator.
	lockedID, lockedRev := seedPromptDoc(t, e, ws, wsDev, wsDev, store.StatusPromptDocTitle, "Private", "My personal status prompt.\n", "")
	code, out = call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev, nil)
	if code != http.StatusOK || dtStr(out, "source") != "workspace" || dtStr(out, "doc") != lockedID || dtNum(out, "rev") != lockedRev {
		t.Fatalf("human_lock owner: %d %v, want own locked doc %s", code, out, lockedID)
	}
	code, out = call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev2, nil)
	if code != http.StatusOK || dtStr(out, "source") != "operator" || dtStr(out, "doc") != opDoc {
		t.Fatalf("human_lock other member: %d %v, want operator fallback %s", code, out, opDoc)
	}

	// Unlocked own doc in ws: wsDev2 sees own doc ("workspace", wins over operator);
	// wsDev now sees 2 copies (its locked one + the workspace one) -> 409 prompt_ambiguous!
	ownID, ownRev := seedPromptDoc(t, e, ws, wsDev2, "", store.StatusPromptDocTitle, "Team", "Workspace team prompt.\n", "")
	code, out = call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev2, nil)
	if code != http.StatusOK || dtStr(out, "source") != "workspace" || dtStr(out, "doc") != ownID || dtNum(out, "rev") != ownRev {
		t.Fatalf("own workspace doc wins: %d %v, want workspace doc=%s rev=%d", code, out, ownID, ownRev)
	}
	code, out = call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev, nil)
	if code != http.StatusConflict || dtStr(out, "error") != "prompt_ambiguous" {
		t.Fatalf("two visible copies for wsDev: %d %v, want 409 prompt_ambiguous", code, out)
	}

	// Second unlocked copy in ws -> wsDev2 also gets 409 prompt_ambiguous.
	seedPromptDoc(t, e, ws, wsDev2, "", store.StatusPromptDocTitle, "Dup", "Second workspace copy.\n", "")
	code, out = call(t, e, ws, http.MethodGet, statusPromptAPI, wsDev2, nil)
	if code != http.StatusConflict || dtStr(out, "error") != "prompt_ambiguous" {
		t.Fatalf("two unlocked copies in ws: %d %v, want 409 prompt_ambiguous", code, out)
	}

	// Empty own doc in a fresh workspace -> 422 prompt_empty.
	wsEmpty := newTenantID("em")
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: wsEmpty, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	emDev := seat(t, e, wsEmpty, rbac.Developer)
	seedPromptDoc(t, e, wsEmpty, emDev, "", store.StatusPromptDocTitle, "", "", "")
	code, out = call(t, e, wsEmpty, http.MethodGet, statusPromptAPI, emDev, nil)
	if code != http.StatusUnprocessableEntity || dtStr(out, "error") != "prompt_empty" {
		t.Fatalf("empty own doc: %d %v, want 422 prompt_empty", code, out)
	}

	// Two unlocked copies in operator workspace -> fresh workspace with 0 own docs gets 409 prompt_ambiguous.
	wsOpDup := newTenantID("od")
	pub2, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: wsOpDup, RootPubKey: pub2}); err != nil {
		t.Fatal(err)
	}
	odDev := seat(t, e, wsOpDup, rbac.Developer)
	seedPromptDoc(t, e, op, opDev, "", store.StatusPromptDocTitle, "Second Op", "Second operator copy.\n", "")
	code, out = call(t, e, wsOpDup, http.MethodGet, statusPromptAPI, odDev, nil)
	if code != http.StatusConflict || dtStr(out, "error") != "prompt_ambiguous" {
		t.Fatalf("two unlocked copies in operator: %d %v, want 409 prompt_ambiguous", code, out)
	}

	// Demo workspace stays on built-in even when operator has 2 copies (never probes operator),
	// and still sees its own copy if the demo workspace defines one.
	assertDemoBuiltInOnly(t, f, "2 operator docs")
	demoDoc, demoRev := seedPromptDoc(t, e, f.demo, f.demoDeveloper, "", store.StatusPromptDocTitle, "Demo", "Demo workspace own prompt.\n", "")
	code, out = call(t, e, f.demo, http.MethodGet, statusPromptAPI, f.demoVisitor, nil)
	if code != http.StatusOK || dtStr(out, "source") != "workspace" || dtStr(out, "doc") != demoDoc || dtNum(out, "rev") != demoRev {
		t.Fatalf("demo own doc: %d %v, want 200 workspace doc=%s rev=%d", code, out, demoDoc, demoRev)
	}
}
