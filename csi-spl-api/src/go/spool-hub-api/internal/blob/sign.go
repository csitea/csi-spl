package blob

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"cloud.google.com/go/storage"
)

// The signer of spec 190 row B1 (SPL-6152; owner HUM-10, t1 bc3df46d, msg
// 653f9c91, Q2 B: "A short-lived signed URL (5 min) issued after the doc
// check"). The hub asks the doc door first; only then does it sign one GET of
// one object, and the browser reads the bytes from the store itself (GCS
// answers Range with 206). A signed URL is a bearer link until it expires: it
// is never logged, stored or written into a doc.
//
//	GCS  a V4 signed URL. On Cloud Run the client library finds the runtime
//	     SA from the metadata server and signs through the IAM Credentials
//	     signBlob call (no key file; step 030 08-hub-self-sign.tf, row T2).
//	     The host is the cnf's (SignHost), else the library's own.
//	S3   the sdk's presigned GetObject.
//	Dir  (lde, tests) an HMAC'd hub URL, served by DirSigner.ServeSigned.
//
// respType and respDisposition are pinned in the signed query
// (response-content-type, response-content-disposition): the store answers
// with them, and a URL whose query is changed no longer verifies.

// Signer issues a signed GET URL for key, valid ttl from now.
type Signer interface {
	SignGet(ctx context.Context, key string, ttl time.Duration, respType, respDisposition string) (url string, expires time.Time, err error)
}

// MaxSignTTL is the longest a V4 signature may live.
const MaxSignTTL = 7 * 24 * time.Hour

// The overridden response headers, by their query names (GCS and S3 alike).
const (
	QueryRespType = "response-content-type"
	QueryRespDisp = "response-content-disposition"
)

var (
	_ Signer = (*GCS)(nil)
	_ Signer = (*S3)(nil)
	_ Signer = DirSigner{}
)

// signable refuses a key that is empty, absolute or climbs out, and a ttl
// outside (0, MaxSignTTL].
func signable(key string, ttl time.Duration) error {
	if key == "" || strings.HasPrefix(key, "/") {
		return fmt.Errorf("sign: bad key %q", key)
	}
	for _, seg := range strings.Split(key, "/") {
		if seg == "" || seg == "." || seg == ".." {
			return fmt.Errorf("sign: bad key %q", key)
		}
	}
	if ttl <= 0 || ttl > MaxSignTTL {
		return fmt.Errorf("sign: ttl %s outside (0, %s]", ttl, MaxSignTTL)
	}
	return nil
}

// respQuery is the response overrides as query values; empty ones are left out.
func respQuery(respType, respDisposition string) url.Values {
	q := url.Values{}
	if respType != "" {
		q.Set(QueryRespType, respType)
	}
	if respDisposition != "" {
		q.Set(QueryRespDisp, respDisposition)
	}
	return q
}

// gcsSign is how a GCS store signs: the URL host, and for tests a fixed
// identity and signing function (nil: the library's own detection, which on
// Cloud Run is the metadata server's SA and signBlob).
type gcsSign struct {
	host  string
	id    string
	bytes func([]byte) ([]byte, error)
}

// gcsExpiresSlack: the library writes X-Goog-Expires as the whole seconds
// from its own clock read to Expires, truncated; reading the clock after us,
// it would write ttl-1. Half a second of slack makes it ttl.
const gcsExpiresSlack = 500 * time.Millisecond

// SignHost sets the host of the signed URLs (cnf); "" keeps the library's.
// Call it once, before the store is shared.
func (g *GCS) SignHost(host string) *GCS { g.sign.host = host; return g }

// SignGet is a V4 signed GET of key (Signer).
func (g *GCS) SignGet(_ context.Context, key string, ttl time.Duration, respType, respDisposition string) (string, time.Time, error) {
	if err := signable(key, ttl); err != nil {
		return "", time.Time{}, err
	}
	now := time.Now()
	u, err := g.bucket.SignedURL(key, &storage.SignedURLOptions{
		Scheme:          storage.SigningSchemeV4,
		Method:          http.MethodGet,
		Expires:         now.Add(ttl + gcsExpiresSlack),
		Hostname:        g.sign.host,
		GoogleAccessID:  g.sign.id,
		SignBytes:       g.sign.bytes,
		QueryParameters: respQuery(respType, respDisposition),
	})
	if err != nil {
		return "", time.Time{}, fmt.Errorf("gcs sign: %w", err)
	}
	return u, now.Add(ttl), nil
}

// DirSigner signs GETs of a Dir as hub URLs: Base + "/" + key, with the
// expiry, the response overrides and an HMAC-SHA256 of all of them under
// Secret in the query. ServeSigned answers them. Base is the hub path the
// route is served at, and is signed too, so a URL of one store never opens
// another. Lde and tests only: a production store is GCS or S3.
type DirSigner struct {
	Dir    Dir
	Secret []byte           // at least 32 bytes
	Base   string           // e.g. /v1/workspace/media-signed/<tenant>
	Now    func() time.Time // nil: time.Now
}

// The query names of a Dir URL.
const (
	QueryDirExpires = "X-Spl-Expires"
	QueryDirSig     = "X-Spl-Signature"
)

// ErrSignature is a Dir URL that does not verify or has expired.
var ErrSignature = errors.New("signed url: bad or expired signature")

func (s DirSigner) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func (s DirSigner) mac(key, exp, respType, respDisposition string) string {
	m := hmac.New(sha256.New, s.Secret)
	m.Write([]byte(strings.Join([]string{http.MethodGet, s.Base + "/" + key, exp, respType, respDisposition}, "\n")))
	return hex.EncodeToString(m.Sum(nil))
}

// SignGet is a hub URL for key (Signer): a path, relative to the hub.
func (s DirSigner) SignGet(_ context.Context, key string, ttl time.Duration, respType, respDisposition string) (string, time.Time, error) {
	if err := signable(key, ttl); err != nil {
		return "", time.Time{}, err
	}
	if len(s.Secret) < 32 {
		return "", time.Time{}, errors.New("dir sign: secret shorter than 32 bytes")
	}
	exp := s.now().Add(ttl).Unix()
	e := strconv.FormatInt(exp, 10)
	q := respQuery(respType, respDisposition)
	q.Set(QueryDirExpires, e)
	q.Set(QueryDirSig, s.mac(key, e, respType, respDisposition))
	segs := strings.Split(key, "/")
	for i := range segs {
		segs[i] = url.PathEscape(segs[i])
	}
	return s.Base + "/" + strings.Join(segs, "/") + "?" + q.Encode(), time.Unix(exp, 0), nil
}

// Verify checks r's query for key: nil, or ErrSignature (a bad key, a
// signature that does not match, or now past the expiry).
func (s DirSigner) Verify(r *http.Request, key string) error {
	q := r.URL.Query()
	e := q.Get(QueryDirExpires)
	exp, err := strconv.ParseInt(e, 10, 64)
	switch {
	case len(s.Secret) < 32, signable(key, time.Second) != nil, err != nil:
		return ErrSignature
	case !hmac.Equal([]byte(q.Get(QueryDirSig)), []byte(s.mac(key, e, q.Get(QueryRespType), q.Get(QueryRespDisp)))):
		return ErrSignature
	case s.now().After(time.Unix(exp, 0)):
		return ErrSignature
	}
	return nil
}

// ServeSigned serves key of s.Dir to a request carrying a URL SignGet made:
// 403 when it does not verify or has expired, 404 when the object is gone,
// else the bytes with the signed type and disposition; Range answers 206.
func (s DirSigner) ServeSigned(w http.ResponseWriter, r *http.Request, key string) {
	if s.Verify(r, key) != nil {
		http.Error(w, "signature does not match or has expired", http.StatusForbidden)
		return
	}
	p, err := s.Dir.path(key)
	if err != nil {
		http.Error(w, "no such object", http.StatusNotFound)
		return
	}
	f, err := os.Open(p)
	if err != nil {
		http.Error(w, "no such object", http.StatusNotFound)
		return
	}
	defer f.Close()
	fi, err := f.Stat()
	if err != nil || fi.IsDir() {
		http.Error(w, "no such object", http.StatusNotFound)
		return
	}
	q, h := r.URL.Query(), w.Header()
	h.Set("Content-Type", "application/octet-stream")
	if t := q.Get(QueryRespType); t != "" {
		h.Set("Content-Type", t)
	}
	if d := q.Get(QueryRespDisp); d != "" {
		h.Set("Content-Disposition", d)
	}
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Cache-Control", "private, max-age=300")
	http.ServeContent(w, r, "", fi.ModTime(), f)
}
