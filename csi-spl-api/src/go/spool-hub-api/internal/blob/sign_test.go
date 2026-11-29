package blob

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/hex"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"cloud.google.com/go/storage"
	"google.golang.org/api/option"
)

// Spec 190 row B1 (SPL-6152): the signer. Red on origin/master: SignGet,
// DirSigner and the Signer interface do not exist (the package does not
// build). Red control of the row: a signer that drops
// response-content-disposition from the signed query fails the header
// asserts below (TestSignGCS, TestSignS3, TestSignDir).
//
//	go test ./internal/blob -run 'Sign' -v

const signDisp = `attachment; filename="0a.pdf"`

// dirSignEnv is a Dir holding a 64-byte object at key, a signer on a fake
// clock and a hub serving its URLs at Base.
func dirSignEnv(t *testing.T, key string) (DirSigner, *time.Time, *httptest.Server) {
	t.Helper()
	d := Dir{Root: t.TempDir()}
	body := make([]byte, 64)
	for i := range body {
		body[i] = byte('a' + i%26)
	}
	if err := d.Put(context.Background(), key, body); err != nil {
		t.Fatal(err)
	}
	now := time.Unix(1_800_000_000, 0)
	s := DirSigner{Dir: d, Secret: []byte(strings.Repeat("k", 32)), Base: "/v1/workspace/media-signed/t1", Now: func() time.Time { return now }}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.ServeSigned(w, r, strings.TrimPrefix(r.URL.Path, s.Base+"/"))
	}))
	t.Cleanup(srv.Close)
	return s, &now, srv
}

func signedGet(t *testing.T, srv *httptest.Server, u, rng string) (*http.Response, []byte) {
	t.Helper()
	req, _ := http.NewRequest(http.MethodGet, srv.URL+u, nil)
	if rng != "" {
		req.Header.Set("Range", rng)
	}
	resp, err := srv.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp, b
}

// TestSignDir: the Dir URL works at 299 s and is 403 at 301 s on a fake
// clock; Range bytes=10-19 answers 206 and 10 bytes; the signed type and
// disposition are the response's; a changed query or another key is 403.
func TestSignDir(t *testing.T) {
	key := "qto-media/doc-1/0a.pdf"
	s, now, srv := dirSignEnv(t, key)
	t0 := *now
	u, exp, err := s.SignGet(context.Background(), key, 300*time.Second, "application/octet-stream", signDisp)
	if err != nil || exp.Sub(t0) != 300*time.Second || !strings.HasPrefix(u, s.Base+"/"+key+"?") {
		t.Fatalf("SignGet: %q %v %v, want %s/%s?... expiring at +300 s", u, exp, err, s.Base, key)
	}
	*now = t0.Add(299 * time.Second)
	resp, b := signedGet(t, srv, u, "")
	if resp.StatusCode != 200 || len(b) != 64 {
		t.Fatalf("at 299 s: %d, %d bytes, want 200 and 64", resp.StatusCode, len(b))
	}
	if got := resp.Header.Get("Content-Disposition"); got != signDisp {
		t.Fatalf("Content-Disposition %q, want %q", got, signDisp)
	}
	if got := resp.Header.Get("Content-Type"); got != "application/octet-stream" {
		t.Fatalf("Content-Type %q", got)
	}
	resp, b = signedGet(t, srv, u, "bytes=10-19")
	if resp.StatusCode != http.StatusPartialContent || string(b) != "klmnopqrst" {
		t.Fatalf("Range 10-19: %d %q, want 206 and 10 bytes", resp.StatusCode, b)
	}
	inline := strings.Replace(u, url.QueryEscape(signDisp), "inline", 1)
	other := strings.Replace(u, "doc-1", "doc-2", 1)
	for name, v := range map[string]string{"a changed disposition": inline, "another key": other} {
		if resp, _ := signedGet(t, srv, v, ""); resp.StatusCode != http.StatusForbidden {
			t.Errorf("%s: %d, want 403", name, resp.StatusCode)
		}
	}
	*now = t0.Add(301 * time.Second)
	if resp, _ := signedGet(t, srv, u, ""); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("at 301 s: %d, want 403", resp.StatusCode)
	}
	for _, bad := range []string{"", "/abs", "a/../b", "a//b"} {
		if _, _, err := s.SignGet(context.Background(), bad, time.Minute, "", ""); err == nil {
			t.Errorf("key %q signed, want refused", bad)
		}
	}
	if _, _, err := (DirSigner{Secret: []byte("short")}).SignGet(context.Background(), key, time.Minute, "", ""); err == nil {
		t.Error("a 5-byte secret signed, want refused")
	}
	t.Logf("dir: 200 at 299 s with the signed disposition, Range 206 + 10 bytes, 403 at 301 s, on a changed query and on another key")
}

// TestSignGCS: a V4 URL on the cnf host, X-Goog-Expires=300, the response
// overrides in the signed query, signed through SignBytes (the signBlob seam)
// with a signature that verifies over what was signed.
func TestSignGCS(t *testing.T) {
	c, err := storage.NewClient(context.Background(), option.WithoutAuthentication())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = c.Close() })
	pk, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	var signed [][]byte
	g := &GCS{client: c, bucket: c.Bucket("ws-bkt"), sign: gcsSign{id: "hub-run@example.iam.gserviceaccount.com",
		bytes: func(b []byte) ([]byte, error) {
			signed = append(signed, b)
			h := sha256.Sum256(b)
			return rsa.SignPKCS1v15(rand.Reader, pk, crypto.SHA256, h[:])
		}}}
	g.SignHost("media.example.net")
	before := time.Now()
	raw, exp, err := g.SignGet(context.Background(), "qto-media/doc-1/0a.pdf", 300*time.Second, "application/octet-stream", signDisp)
	if err != nil {
		t.Fatal(err)
	}
	u, _ := url.Parse(raw)
	q := u.Query()
	switch {
	case u.Host != "media.example.net" || u.Path != "/ws-bkt/qto-media/doc-1/0a.pdf":
		t.Fatalf("url %s://%s%s, want the cnf host and /<bucket>/<key>", u.Scheme, u.Host, u.Path)
	case q.Get("X-Goog-Expires") != "300" || q.Get("X-Goog-Algorithm") != "GOOG4-RSA-SHA256":
		t.Fatalf("X-Goog-Expires %q, algorithm %q, want 300 and V4", q.Get("X-Goog-Expires"), q.Get("X-Goog-Algorithm"))
	case q.Get(QueryRespDisp) != signDisp || q.Get(QueryRespType) != "application/octet-stream":
		t.Fatalf("signed query disposition %q type %q, want %q and octet-stream", q.Get(QueryRespDisp), q.Get(QueryRespType), signDisp)
	case !strings.HasPrefix(q.Get("X-Goog-Credential"), "hub-run@example.iam.gserviceaccount.com/"):
		t.Fatalf("credential %q", q.Get("X-Goog-Credential"))
	case exp.Sub(before) < 300*time.Second || exp.Sub(before) > 302*time.Second:
		t.Fatalf("expires in %s, want 300 s", exp.Sub(before))
	case len(signed) != 1:
		t.Fatalf("SignBytes called %d times, want 1", len(signed))
	}
	sig, _ := hex.DecodeString(q.Get("X-Goog-Signature"))
	h := sha256.Sum256(signed[0])
	if err := rsa.VerifyPKCS1v15(&pk.PublicKey, crypto.SHA256, h[:], sig); err != nil {
		t.Fatalf("X-Goog-Signature does not verify: %v", err)
	}
	if _, _, err := g.SignGet(context.Background(), "k", 8*24*time.Hour, "", ""); err == nil {
		t.Fatal("an 8-day ttl signed, want refused")
	}
	t.Logf("gcs: V4 on the cnf host, X-Goog-Expires=300, disposition and type in the signed query, one SignBytes call, signature verifies")
}

// TestSignS3: the sdk presign carries X-Amz-Expires=300 and the overrides.
func TestSignS3(t *testing.T) {
	s := openTestS3(t)
	raw, exp, err := s.SignGet(context.Background(), "qto-media/doc-1/0a.pdf", 300*time.Second, "application/octet-stream", signDisp)
	if err != nil {
		t.Fatal(err)
	}
	u, _ := url.Parse(raw)
	q := u.Query()
	if q.Get("X-Amz-Expires") != "300" || q.Get(QueryRespDisp) != signDisp || q.Get(QueryRespType) != "application/octet-stream" ||
		q.Get("X-Amz-Signature") == "" || !strings.HasSuffix(u.Path, "/bkt/qto-media/doc-1/0a.pdf") {
		t.Fatalf("presigned %s: expires %q disposition %q type %q", u.Path, q.Get("X-Amz-Expires"), q.Get(QueryRespDisp), q.Get(QueryRespType))
	}
	if d := time.Until(exp); d < 298*time.Second || d > 300*time.Second {
		t.Fatalf("expires in %s", d)
	}
	t.Logf("s3: presigned GET, X-Amz-Expires=300, disposition and type in the signed query")
}

// TestSignDirMissing: a signed URL of an object that is gone is 404.
func TestSignDirMissing(t *testing.T) {
	s, _, srv := dirSignEnv(t, "qto-media/doc-1/a.mp4")
	if err := os.Remove(filepath.Join(s.Dir.Root, "qto-media", "doc-1", "a.mp4")); err != nil {
		t.Fatal(err)
	}
	u, _, _ := s.SignGet(context.Background(), "qto-media/doc-1/a.mp4", time.Minute, "video/mp4", "inline")
	if resp, _ := signedGet(t, srv, u, ""); resp.StatusCode != http.StatusNotFound {
		t.Fatalf("gone object: %d, want 404", resp.StatusCode)
	}
}
