package hub_test

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 190 row H2 (SPL-6152): POST /v1/workspace/doctree/{doc}/media/{name}/url
// on testkit Postgres, with the workspace's Dir store (its signer is the
// hub's own HMAC route). Red on origin/master: the route does not exist,
// every issue below answers 405. Red control of the row: the route without
// docMediaDoor's DocHeadOf must FAIL the 404 tests. Today the media index
// read (DocMediaNamed: tenant filter, RLS human_lock) refuses the same
// cases on its own, so TestWorkspaceDocMediaURLAsksTheDocRead is the one
// that fails without DocHeadOf: a doc read that refuses (a check only the
// doc read knows, as spec 114's grants will be, C1) with the index row still
// there (the commit body holds the runs).
//
//	go test ./internal/hub -run 'WorkspaceDocMediaURL' -v

// mediaURL asks doc's issue route for name as member as (or with bearer).
func mediaURL(t *testing.T, e *env, tid, doc, name, as, bearer string) (int, map[string]any, http.Header) {
	t.Helper()
	req, _ := http.NewRequest(http.MethodPost, e.url(tid)+doc+"/media/"+name+"/url", nil)
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	} else {
		req.Header.Set(memberHeader, as)
	}
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	out := map[string]any{}
	_ = json.NewDecoder(resp.Body).Decode(&out)
	return resp.StatusCode, out, resp.Header
}

// mediaFetch GETs a signed URL as a stranger: no session, no token.
func mediaFetch(t *testing.T, e *env, tid, signed, rng string) (*http.Response, []byte) {
	t.Helper()
	req, _ := http.NewRequest(http.MethodGet, e.url(tid)+signed, nil)
	if rng != "" {
		req.Header.Set("Range", rng)
	}
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp, b
}

// mediaUp stores body in doc and answers its name.
func mediaUp(t *testing.T, e *env, tid, doc, as, ctype, filename string, body []byte) string {
	t.Helper()
	code, out := mediaPost(t, e, tid, doc, as, "", ctype, filename, bytes.NewReader(body), int64(len(body)))
	if code != http.StatusCreated && code != http.StatusOK {
		t.Fatalf("upload %s: %d %v", ctype, code, out)
	}
	return dtStr(out, "name")
}

// TestWorkspaceDocMediaURLIssue: a reader gets {url, expires_at} 300 s out,
// no-store; the URL needs no session, answers the bytes inline with the
// stored type and Range 206; a kind "file" URL is an octet-stream
// attachment; an agent token is issued one too; the log holds no signature.
func TestWorkspaceDocMediaURLIssue(t *testing.T) {
	var logs bytes.Buffer
	sw := &syncWriter{w: &logs}
	e, _, tid, as, doc := mediaEnv(t, func(o *hub.Options) { o.Log = zerolog.New(sw) })
	clip := mp4Of(4096)
	name := mediaUp(t, e, tid, doc, as, "video/mp4", "", clip)
	reader := seat(t, e, tid, rbac.Tester) // another member, not the uploader
	before := time.Now()
	code, out, h := mediaURL(t, e, tid, doc, name, reader, "")
	if code != http.StatusOK || h.Get("Cache-Control") != "no-store" {
		t.Fatalf("issue: %d %v Cache-Control %q, want 200 no-store", code, out, h.Get("Cache-Control"))
	}
	exp, err := time.Parse(time.RFC3339, dtStr(out, "expires_at"))
	if d := exp.Sub(before); err != nil || d < 299*time.Second || d > 301*time.Second {
		t.Fatalf("expires_at %q is %s out, want 300 s", dtStr(out, "expires_at"), d)
	}
	signed := dtStr(out, "url")
	resp, b := mediaFetch(t, e, tid, signed, "")
	if resp.StatusCode != 200 || !bytes.Equal(b, clip) || resp.Header.Get("Content-Type") != "video/mp4" || resp.Header.Get("Content-Disposition") != "inline" {
		t.Fatalf("signed GET: %d, %d bytes, type %q, disposition %q", resp.StatusCode, len(b), resp.Header.Get("Content-Type"), resp.Header.Get("Content-Disposition"))
	}
	if resp, b := mediaFetch(t, e, tid, signed, "bytes=10-19"); resp.StatusCode != http.StatusPartialContent || len(b) != 10 {
		t.Fatalf("Range 10-19: %d, %d bytes, want 206 and 10", resp.StatusCode, len(b))
	}
	if resp, _ := mediaFetch(t, e, tid, strings.Replace(signed, "inline", "attachment", 1), ""); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("a changed disposition: %d, want 403", resp.StatusCode)
	}
	pdf := mediaUp(t, e, tid, doc, as, "application/pdf", "report.pdf", []byte("%PDF-1.7 hello"))
	code, out, _ = mediaURL(t, e, tid, doc, pdf, reader, "")
	q, _ := url.ParseQuery(strings.SplitN(dtStr(out, "url"), "?", 2)[1])
	if code != 200 || q.Get("response-content-type") != "application/octet-stream" || q.Get("response-content-disposition") != `attachment; filename="`+pdf+`"` {
		t.Fatalf("kind file: %d, signed type %q disposition %q", code, q.Get("response-content-type"), q.Get("response-content-disposition"))
	}
	if resp, _ := mediaFetch(t, e, tid, dtStr(out, "url"), ""); resp.Header.Get("Content-Type") != "application/octet-stream" || !strings.HasPrefix(resp.Header.Get("Content-Disposition"), "attachment") {
		t.Fatalf("kind file GET: type %q disposition %q", resp.Header.Get("Content-Type"), resp.Header.Get("Content-Disposition"))
	}
	b2 := e.box(tid, "box-media-url", "CLE-09")
	e.pin(tid, b2)
	if code, out, _ := mediaURL(t, e, tid, doc, name, "", e.uploadToken(tid, b2)); code != 200 || dtStr(out, "url") == "" {
		t.Fatalf("agent token: %d %v, want 200", code, out)
	}
	sig, _ := url.ParseQuery(strings.SplitN(signed, "?", 2)[1])
	for _, leak := range []string{"X-Goog-Signature", "X-Spl-Signature", sig.Get("X-Spl-Signature")} {
		if strings.Contains(sw.String(), leak) {
			t.Fatalf("the hub log holds %q", leak)
		}
	}
	t.Logf("issue: 200 no-store, expires_at +%s; signed GET without a session 200 video/mp4 inline, Range 206 + 10, changed query 403; file octet-stream attachment; agent 200; log holds no signature",
		exp.Sub(before).Round(time.Second))
}

// TestWorkspaceDocMediaURLDoor: another workspace's sha, another doc's sha,
// a doc locked to someone else, an unknown name and an unknown doc all
// answer the same 404 not_found; a member without docs.read is 403.
func TestWorkspaceDocMediaURLDoor(t *testing.T) {
	e, _, tid, as, doc := mediaEnv(t)
	name := mediaUp(t, e, tid, doc, as, "video/mp4", "", mp4Of(2048))
	doc2 := docTreeAPI + "/" + dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI, as, map[string]any{"title": "other"}, 200), "id")
	owner := seat(t, e, tid, rbac.Admin)
	locked := docTreeAPI + "/" + dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI, owner, map[string]any{"title": "mine", "restricted": true}, 200), "id")
	lockedName := mediaUp(t, e, tid, locked, owner, "video/mp4", "", mp4Of(3072))
	other, _ := e.tenant()
	oas := seat(t, e, other, "developer")
	odoc := docTreeAPI + "/" + dtStr(mustCall(t, e, other, http.MethodPost, docTreeAPI, oas, map[string]any{"title": "theirs"}, 200), "id")
	for _, c := range []struct {
		what, tid, doc, name, as string
	}{
		{"another workspace's sha", other, odoc, name, oas},
		{"another workspace asking for this doc", other, doc, name, oas},
		{"another doc's sha", tid, doc2, name, as},
		{"a doc locked to someone else", tid, locked, lockedName, as},
		{"an unknown name", tid, doc, strings.Repeat("0", 64) + ".mp4", as},
		{"a malformed name", tid, doc, "..%2f..%2fx", as},
		{"an unknown doc", tid, docTreeAPI + "/" + uuidV4(), name, as},
	} {
		if code, out, _ := mediaURL(t, e, c.tid, c.doc, c.name, c.as, ""); code != http.StatusNotFound || dtStr(out, "error") != "not_found" || dtStr(out, "url") != "" {
			t.Errorf("%s: %d %v, want 404 not_found", c.what, code, out)
		}
	}
	if code, out, _ := mediaURL(t, e, tid, doc, name, seat(t, e, tid, rbac.TimeAccountant), ""); code != http.StatusForbidden {
		t.Errorf("a member without docs.read: %d %v, want 403", code, out)
	}
	if code, out, _ := mediaURL(t, e, tid, locked, lockedName, owner, ""); code != http.StatusOK {
		t.Fatalf("CONTROL: the locked doc's own human: %d %v, want 200", code, out)
	}
	t.Logf("door: other workspace, other doc, locked to another, unknown name, malformed, unknown doc 404 not_found; no docs.read 403; the lock's human 200")
}

// TestWorkspaceDocMediaURLExpires: on the hub's clock the Dir URL works at
// 299 s and is 403 at 301 s.
func TestWorkspaceDocMediaURLExpires(t *testing.T) {
	now := time.Now()
	e, _, tid, as, doc := mediaEnv(t, func(o *hub.Options) { o.Now = func() time.Time { return now } })
	name := mediaUp(t, e, tid, doc, as, "audio/mpeg", "", append([]byte("ID3"), make([]byte, 600)...))
	_, out, _ := mediaURL(t, e, tid, doc, name, as, "")
	t0 := now
	now = t0.Add(299 * time.Second)
	if resp, _ := mediaFetch(t, e, tid, dtStr(out, "url"), ""); resp.StatusCode != 200 || resp.Header.Get("Content-Type") != "audio/mpeg" {
		t.Fatalf("at 299 s: %d %q, want 200 audio/mpeg", resp.StatusCode, resp.Header.Get("Content-Type"))
	}
	now = t0.Add(301 * time.Second)
	if resp, _ := mediaFetch(t, e, tid, dtStr(out, "url"), ""); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("at 301 s: %d, want 403", resp.StatusCode)
	}
}

// docReadDenied is the real store, but the doc read (DocHeadOf) refuses the
// docs in deny, as a doc-level check the media index does not know would.
type docReadDenied struct {
	*store.Postgres
	deny *sync.Map
}

func (d docReadDenied) DocHeadOf(ctx context.Context, tenant, doc string) (store.DocHead, error) {
	if _, no := d.deny.Load(doc); no {
		return store.DocHead{}, store.ErrDocNotFound
	}
	return d.Postgres.DocHeadOf(ctx, tenant, doc)
}

// TestWorkspaceDocMediaURLAsksTheDocRead: the issue asks the doc read on
// every call (C1): once it refuses the doc, the next issue is 404, though
// the media index still names the file.
func TestWorkspaceDocMediaURLAsksTheDocRead(t *testing.T) {
	deny := &sync.Map{}
	e, _, tid, as, doc := mediaEnv(t, func(o *hub.Options) {
		if pg, ok := o.Store.(*store.Postgres); ok {
			o.Store = docReadDenied{pg, deny}
		}
	})
	name := mediaUp(t, e, tid, doc, as, "video/mp4", "", mp4Of(2048))
	if code, out, _ := mediaURL(t, e, tid, doc, name, as, ""); code != http.StatusOK {
		t.Fatalf("CONTROL: before the refusal: %d %v, want 200", code, out)
	}
	deny.Store(strings.TrimPrefix(doc, docTreeAPI+"/"), true)
	if code, out, _ := mediaURL(t, e, tid, doc, name, as, ""); code != http.StatusNotFound || dtStr(out, "url") != "" {
		t.Fatalf("the doc read refuses: %d %v, want 404 and no url", code, out)
	}
	t.Logf("doc read: 200 while it admits, 404 on the next issue once it refuses (the index row still there)")
}
