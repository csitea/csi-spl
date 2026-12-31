package marketing

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
)

// SPL-8722: a reset, a body cut half way and a 5xx are read once more; a 4xx
// and an index that does not hold what it must are asked for exactly once.
func TestFetchBlogIndexTriesOnceMore(t *testing.T) {
	const index = `{"locales":{"en":[{"id":"2026-10-12-new-post","title":"New post"}]}}`
	body := map[string]string{"200": index, "cut": index[:20], "broken": index[:20], "no-en": `{"locales":{}}`}
	for _, tc := range []struct{ answers, want string }{ // one answer per read; want: in the error, "" = the post
		{"reset 200", ""}, {"cut 200", ""}, {"502 200", ""},
		{"reset reset", "connection reset"}, {"reset 503", "HTTP 503"}, {"502 hang", "deadline exceeded"},
		{"404", "HTTP 404"}, {"broken", "blog index"}, {"no-en", "no en locale"}, // controls
	} {
		answers := strings.Fields(tc.answers)
		var reads atomic.Int32
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			a := answers[min(int(reads.Add(1)), len(answers))-1]
			switch a {
			case "reset":
				c, _, _ := w.(http.Hijacker).Hijack()
				_ = c.(*net.TCPConn).SetLinger(0) // close sends an RST
				_ = c.Close()
				return
			case "hang":
				<-r.Context().Done()
			case "cut":
				w.Header().Set("Content-Length", "4096")
			}
			if code, err := strconv.Atoi(a); err == nil {
				w.WriteHeader(code)
			}
			_, _ = io.WriteString(w, body[a])
		}))
		posts, err := FetchBlogIndex(context.Background(), srv.Client(), srv.URL)
		srv.Close()
		ok := err == nil && len(posts) == 1
		if tc.want != "" {
			ok = err != nil && strings.Contains(err.Error(), tc.want)
		}
		if n := int(reads.Load()); !ok || n != len(answers) {
			t.Errorf("%s: %d reads, posts %v, err %v; want error %q", tc.answers, n, posts, err, tc.want)
		}
	}
}

func TestFetchBlogIndexStopsWithItsContext(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	reads := 0
	c := &http.Client{Transport: roundTripFunc(func(*http.Request) (*http.Response, error) {
		reads++
		cancel()
		return nil, io.ErrUnexpectedEOF
	})}
	if _, err := FetchBlogIndex(ctx, c, "http://blog.example.com"); err == nil || reads != 1 {
		t.Fatalf("err %v after %d reads, want an error after 1", err, reads)
	}
}
