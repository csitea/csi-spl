package main

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const shareTok = "tok-never-printed"

// shareHub answers each call with status and answer; it records "METHOD path body".
func shareHub(t *testing.T, status int, answer string) *[]string {
	t.Helper()
	calls := &[]string{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		*calls = append(*calls, r.Method+" "+r.URL.EscapedPath()+" "+string(b))
		if r.Header.Get("Authorization") != "Bearer "+shareTok || r.Header.Get("Content-Type") != "application/json" {
			t.Errorf("headers = %v", r.Header)
		}
		w.Header().Set("Location", "/elsewhere")
		w.WriteHeader(status)
		io.WriteString(w, answer) //nolint:errcheck
	}))
	t.Cleanup(srv.Close)
	t.Setenv("SPOOL_HUB_OPERATOR_AUDIENCE", srv.URL+"/")
	t.Setenv("GOOGLE_APPLICATION_CREDENTIALS", shareTmp(t, "{}"))
	mint := operatorIDToken
	t.Cleanup(func() { operatorIDToken = mint })
	operatorIDToken = func(_ context.Context, aud, _ string) (string, error) {
		if aud != srv.URL {
			t.Errorf("audience = %q", aud)
		}
		return shareTok, nil
	}
	return calls
}

func shareTmp(t *testing.T, body string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "file.json")
	if err := os.WriteFile(p, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

func shareSet(t *testing.T, body string) []string {
	t.Helper()
	return []string{"set", "--tenant", "a/b c", "--file", shareTmp(t, body)}
}

// TestClusterShareCalls: a verb is one request on the escaped path, set with the
// file's bytes; a refusal exits 1 with the hub's body as sent, no token in it.
func TestClusterShareCalls(t *testing.T) {
	const path, sched = " /v1/operator/workspaces/a%2Fb%20c/cluster-share ", "{\"workspace_id\": \"other\",\n \"windows\":[]}"
	set := shareSet(t, sched)
	for _, c := range []struct {
		args   []string
		status int
		answer string
		rc     int
	}{
		{[]string{"get", "--tenant", "a/b c"}, 200, `{"workspace_id":"a/b c","schedule":null}`, 0},
		{[]string{"delete", "--tenant", "a/b c"}, 204, "", 0},
		{set, 200, `{"schedule":{}}`, 0},
		{set, 400, `{"error":"schedule_overcommit","at":"2026-12-07T16:00:00Z","sum_min_pct":105,"workspaces":["a","b"]}`, 1},
		{set, 400, `{"error":"bad_schedule","detail":"workspace_id is not the workspace of the path"}`, 1},
		{set, 404, `{"error":"not_found"}`, 1},
		{set, 503, `{"error":"not_migrated"}`, 1},
		{set, 307, "moved", 1},
	} {
		calls := shareHub(t, c.status, c.answer)
		rc, out, errOut := capture(t, "", func() int { return run(append([]string{"cluster-share"}, c.args...)) })
		got, other := out, errOut
		if c.rc != 0 {
			got, other = errOut, out
		}
		if rc != c.rc || !strings.Contains(got, c.answer) || other != "" || strings.Contains(got, shareTok) {
			t.Errorf("%v %d: rc %d out %q err %q", c.args, c.status, rc, out, errOut)
		}
		want := map[string]string{"get": "GET" + path, "delete": "DELETE" + path, "set": "PUT" + path + sched}[c.args[0]]
		if len(*calls) != 1 || (*calls)[0] != want {
			t.Errorf("%v: calls %q, want one %q", c.args, *calls, want)
		}
	}
}

// TestClusterShareSendsNothing: wrong use exits 2, no token and no hub exit 1.
func TestClusterShareSendsNothing(t *testing.T) {
	get := []string{"get", "--tenant", "acme"}
	calls := shareHub(t, 200, "{}")
	runVerbCases(t, cmdClusterShare, []verbCase{
		{"no verb", nil, 2, "usage: spool cluster-share"},
		{"status", []string{"status"}, 2, "status and check are not there yet"},
		{"check", []string{"check", "--tenant", "acme"}, 2, `no verb "check" here`},
		{"no tenant", []string{"get"}, 2, "--tenant is needed"},
		{"extra word", append(get, "x"), 2, "no other word"},
		{"unknown flag", append(get, "--token", "x"), 2, "not defined"},
		{"set without --file", []string{"set", "--tenant", "acme"}, 2, "--file with set only"},
		{"missing file", []string{"set", "--tenant", "acme", "--file", filepath.Join(t.TempDir(), "none")}, 2, "no such file"},
		{"empty file", shareSet(t, ""), 2, "empty or not JSON"},
		{"not JSON", shareSet(t, "timezone: UTC"), 2, "empty or not JSON"},
	})
	for _, c := range [][2]string{{"GOOGLE_APPLICATION_CREDENTIALS", ""}, {"GOOGLE_APPLICATION_CREDENTIALS", "/no/key.json"},
		{"SPOOL_HUB_OPERATOR_AUDIENCE", ""}} {
		t.Setenv(c[0], c[1])
		rc, out, errOut := capture(t, "", func() int { return cmdClusterShare(get) })
		if rc != 2 || out != "" || !strings.Contains(errOut, "$"+c[0]) || strings.Count(errOut, "\n") != 1 {
			t.Errorf("%s=%q: rc %d out %q err %q, want one line that names it", c[0], c[1], rc, out, errOut)
		}
	}
	if len(*calls) != 0 {
		t.Errorf("the hub was called: %q", *calls)
	}
	dead := httptest.NewServer(nil)
	dead.Close()
	operatorIDToken = func(context.Context, string, string) (string, error) { return shareTok, nil }
	t.Setenv("SPOOL_HUB_OPERATOR_AUDIENCE", dead.URL)
	t.Setenv("GOOGLE_APPLICATION_CREDENTIALS", shareTmp(t, "{}"))
	runVerbCases(t, cmdClusterShare, []verbCase{{"dead hub", get, 1, "the hub did not answer"}})
}

// TestClusterShareShowsNoSecret: neither the key file's content nor a token is
// printed: not by the real mint (a broken key, a token service that quotes the
// request) and not when the hub sends the token back.
func TestClusterShareShowsNoSecret(t *testing.T) {
	const secret = "key-content-never-printed"
	mint, asked := operatorIDToken, 0
	tokens := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		asked++
		http.Error(w, secret, http.StatusBadRequest)
	}))
	defer tokens.Close()
	priv, err := rsa.GenerateKey(rand.Reader, 3072)
	if err != nil {
		t.Fatal(err)
	}
	block := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(priv)})
	keyFile := func(private string) string {
		b, _ := json.Marshal(map[string]string{"type": "service_account", "client_email": secret, "private_key_id": secret,
			"private_key": private, "token_uri": tokens.URL})
		return string(b)
	}
	get := []string{"get", "--tenant", "acme"}
	quiet := func(name, want string) {
		t.Helper()
		rc, out, errOut := capture(t, "", func() int { return cmdClusterShare(get) })
		all := out + errOut
		if rc != 1 || !strings.Contains(errOut, want) || strings.Contains(all, secret) || strings.Contains(all, shareTok) ||
			strings.Contains(all, "PRIVATE KEY") {
			t.Errorf("%s: rc %d out %q err %q, want %q and no secret", name, rc, out, errOut, want)
		}
	}
	calls := shareHub(t, 400, `{"error":"echo","detail":"`+shareTok+`"}`)
	quiet("the hub sends the token back", `"detail":"[id token]"`)
	operatorIDToken = mint
	for _, body := range []string{secret, `{"type":"` + secret + `"}`, keyFile(secret), keyFile(string(block))} {
		t.Setenv("GOOGLE_APPLICATION_CREDENTIALS", shareTmp(t, body))
		quiet("real mint", "no operator id token")
	}
	if len(*calls) != 1 || asked == 0 {
		t.Errorf("hub calls %q, token service asked %d times", *calls, asked)
	}
}
