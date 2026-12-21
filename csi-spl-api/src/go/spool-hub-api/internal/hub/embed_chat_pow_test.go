package hub_test

import (
	"io"
	"net/http"
	"net/http/httptest"
	"os/exec"
	"path/filepath"
	"testing"
)

// specs/121 T105 + T202 (SPL-8846): the served chat page meets the hub's
// proof of work. The page's own script runs in node (embedassets/testdata/
// livehub.test.mjs) against this hub at the default PowBits: its first post
// is 428, it solves the challenge and the second post is 201. CONTROL: the
// chat.html of before SPL-8846 never solved it and showed "Not sent".
func TestEmbedChatPageSolvesTheProof(t *testing.T) {
	nodeBin, err := exec.LookPath("node")
	if err != nil {
		t.Skip("node not on PATH: the chat page's script needs it")
	}
	e := embedEnv(t, true)
	pg := pgOnly(t, e)
	tid, _ := e.tenant()
	embed := seedEmbed(t, pg, tid, true)

	// The page calls the hub by path; this front forwards each call to the
	// tenant's host, as the hub's own domain would.
	front := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		req, _ := http.NewRequest(r.Method, e.url(tid)+r.URL.RequestURI(), r.Body)
		req.Header = r.Header.Clone()
		resp, err := e.client.Do(req)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		for k, v := range resp.Header {
			w.Header()[k] = v
		}
		w.WriteHeader(resp.StatusCode)
		io.Copy(w, resp.Body) //nolint:errcheck
	}))
	t.Cleanup(front.Close)

	const line = "Hello, what does the spool cost? äö"
	script, _ := filepath.Abs(filepath.Join("embedassets", "testdata", "livehub.test.mjs"))
	out, err := exec.Command(nodeBin, script, "embedassets", front.URL, embed, line).CombinedOutput()
	if err != nil {
		t.Fatalf("chat page: %v\n%s", err, out)
	}
	t.Log(string(out))
}
