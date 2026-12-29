package mcp

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	sdk "github.com/modelcontextprotocol/go-sdk/mcp"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit/fakehub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

const task = "11111111-1111-4111-8111-111111111111"

// side is one spool root driven either by the real CLI binary or by MCP tools.
type side struct {
	cfg  *config.Config
	root string // the per-side temp dir, normalised to <ROOT> before comparing
}

// harness holds a CLI side and an MCP side over twin empty roots, so the same
// inputs must yield the same files and return values.
type harness struct {
	t        *testing.T
	bin      string
	cli, mcp side
	cs       *sdk.ClientSession
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	bin := filepath.Join(t.TempDir(), "spool")
	build := exec.Command("go", "build", "-o", bin, "../../cmd/spool")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build spool: %v\n%s", err, out)
	}

	// Local mode: no keys, no pins on either side.
	cliCfg := testkit.NewConfig(t)
	mcpCfg := testkit.NewConfig(t)
	testkit.Agents(t, cliCfg, "c-007")
	testkit.Agents(t, mcpCfg, "c-007")

	ctx := context.Background()
	ct, st := sdk.NewInMemoryTransports()
	if _, err := NewServer(mcpCfg, "test").Connect(ctx, st, nil); err != nil {
		t.Fatalf("server connect: %v", err)
	}
	cs, err := sdk.NewClient(&sdk.Implementation{Name: "sc-004", Version: "test"}, nil).Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client connect: %v", err)
	}
	t.Cleanup(func() { cs.Close() })

	return &harness{
		t: t, bin: bin, cs: cs,
		cli: side{cliCfg, filepath.Dir(cliCfg.SpoolRoot)},
		mcp: side{mcpCfg, filepath.Dir(mcpCfg.SpoolRoot)},
	}
}

// scrubSpoolEnv drops every SPOOL_* entry of env, so a CLI child built from
// the caller's environment reads only the SPOOL_* vars the test sets: the MCP
// side runs on a clean testkit config, and an inherited SPOOL_HUB_URL,
// SPOOL_DIR_LAYOUT or SPOOL_MSG_VERSION would break the parity (b47-01).
func scrubSpoolEnv(env []string) []string {
	out := make([]string, 0, len(env))
	for _, kv := range env {
		if !strings.HasPrefix(kv, "SPOOL_") {
			out = append(out, kv)
		}
	}
	return out
}

// run invokes the CLI verb and returns stdout without its final newline, the
// stderr line, and the exit code.
func (h *harness) run(args ...string) (string, string, int) {
	h.t.Helper()
	cmd := exec.Command(h.bin, args...)
	// SPOOL_NOTIFY_CMD=off: the MCP side (testkit config) has no terminal leg,
	// so the CLI must not inherit the box's notifier either. On an agent box the
	// caller's shell sets it, and the notifier rings a real pane and writes
	// <agent>/lifetime/poke-ledger.tsv into this test's root (SPL-6511).
	cmd.Env = append(scrubSpoolEnv(os.Environ()),
		"SPOOL_ROOT="+h.cli.cfg.SpoolRoot, "SPOOL_KEYS_DIR="+h.cli.cfg.KeysDir,
		"SPOOL_PINS_DIR="+h.cli.cfg.PinsDir, "SPOOL_LOG_LEVEL=error",
		"SPOOL_NOTIFY_CMD=off")
	var out, errb bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &errb
	err := cmd.Run()
	rc := 0
	if ee, ok := err.(*exec.ExitError); ok {
		rc = ee.ExitCode()
	} else if err != nil {
		h.t.Fatalf("run %v: %v", args, err)
	}
	return strings.TrimSuffix(out.String(), "\n"), strings.TrimSpace(errb.String()), rc
}

// call invokes an MCP tool and returns its text content blocks and IsError.
func (h *harness) call(name string, args map[string]any) ([]string, bool) {
	h.t.Helper()
	res, err := h.cs.CallTool(context.Background(), &sdk.CallToolParams{Name: name, Arguments: args})
	if err != nil {
		h.t.Fatalf("call %s: protocol error %v", name, err)
	}
	var texts []string
	for _, c := range res.Content {
		if tc, ok := c.(*sdk.TextContent); ok {
			texts = append(texts, tc.Text)
		}
	}
	return texts, res.IsError
}

// same asserts a CLI stdout and an MCP text are equal once each side's root is
// replaced by <ROOT> and the per-send nonce fields are masked.
func (h *harness) same(what, cli, mcp string) {
	h.t.Helper()
	c, m := h.norm(cli, h.cli), h.norm(mcp, h.mcp)
	if c != m {
		h.t.Errorf("%s differs:\n cli: %s\n mcp: %s", what, c, m)
	}
}

var nonceRe = regexp.MustCompile(`"(msg_id|ts|sig)":"[^"]*"`)
var tsRe = regexp.MustCompile(`\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ`)

func (h *harness) norm(s string, sd side) string {
	s = strings.ReplaceAll(s, sd.root, "<ROOT>")
	s = nonceRe.ReplaceAllString(s, `"$1":"*"`)
	return tsRe.ReplaceAllString(s, "<TS>")
}

// tree returns rel-path -> normalised content of every file under dir.
func (h *harness) tree(sd side, dir string) map[string]string {
	h.t.Helper()
	out := map[string]string{}
	base := filepath.Join(sd.cfg.SpoolRoot, dir)
	filepath.Walk(base, func(p string, info os.FileInfo, err error) error {
		if err != nil || info.IsDir() {
			return err
		}
		b, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(base, p)
		if strings.HasSuffix(rel, ".json") {
			rel = "<msg>.json" // name carries ts + msg_id; counted, not compared
			for out[rel] != "" {
				rel += "+"
			}
		}
		out[rel] = h.norm(string(b), sd)
		return nil
	})
	return out
}

func (h *harness) sameTree(dir string) {
	h.t.Helper()
	c, m := h.tree(h.cli, dir), h.tree(h.mcp, dir)
	ck, mk := keys(c), keys(m)
	if strings.Join(ck, ",") != strings.Join(mk, ",") {
		h.t.Fatalf("%s: file sets differ: cli %v, mcp %v", dir, ck, mk)
	}
	for _, k := range ck {
		if c[k] != m[k] {
			h.t.Errorf("%s/%s differs:\n cli: %s\n mcp: %s", dir, k, c[k], m[k])
		}
	}
}

// TestSC004MCPEqualsCLI is spec 002 SC-004: every MCP tool and its CLI verb give
// identical files and return values for the same inputs, an unsigned send from
// an agent with no key works on both, and a refusal (hash mismatch) is a tool
// error carrying the CLI's reason and exit 78.
func TestSC004MCPEqualsCLI(t *testing.T) {
	h := newHarness(t)

	src := filepath.Join(t.TempDir(), "patch.txt")
	if err := os.WriteFile(src, []byte("patch-bytes\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	// put-file
	cliPut, _, rc := h.run("put-file", src)
	mcpPut, isErr := h.call("spool_put_file", map[string]any{"path": src})
	if rc != 0 || isErr || len(mcpPut) != 1 {
		t.Fatalf("put-file: rc=%d isErr=%v content=%v", rc, isErr, mcpPut)
	}
	if cliPut != mcpPut[0] {
		t.Errorf("put-file return differs:\n cli: %s\n mcp: %s", cliPut, mcpPut[0])
	}
	h.sameTree("files")
	var put struct {
		FileID string `json:"file_id"`
	}
	json.Unmarshal([]byte(cliPut), &put)

	// send
	cliSend, _, rc := h.run("send", "--from", "g-003", "--to", "c-007", "--task", task,
		"--kind", "task", "--body", "review this", "--file-id", put.FileID)
	mcpSend, isErr := h.call("spool_send", map[string]any{"from": "g-003", "to": "c-007",
		"task_id": task, "kind": "task", "body": "review this", "file_ids": []string{put.FileID}})
	if rc != 0 || isErr {
		t.Fatalf("send: rc=%d isErr=%v content=%v", rc, isErr, mcpSend)
	}
	h.same("send return", cliSend, mcpSend[0])
	h.sameTree("c-007/inbox")
	h.sameTree("g-003/outbox")

	// tail, human and NDJSON
	cliTail, _, _ := h.run("tail", "--task", task)
	mcpTail, _ := h.call("spool_tail", map[string]any{"task_id": task})
	h.same("tail", cliTail+"\n", mcpTail[0])
	cliTailJ, _, _ := h.run("tail", "--task", task, "--json")
	mcpTailJ, _ := h.call("spool_tail", map[string]any{"task_id": task, "json": true})
	h.same("tail --json", cliTailJ+"\n", mcpTailJ[0])

	// recv --ack, then an empty recv
	cliRecv, _, rc := h.run("recv", "--as", "c-007", "--ack")
	mcpRecv, isErr := h.call("spool_recv", map[string]any{"as": "c-007", "ack": true})
	if rc != 0 || isErr {
		t.Fatalf("recv: rc=%d isErr=%v content=%v", rc, isErr, mcpRecv)
	}
	h.same("recv --ack", cliRecv, mcpRecv[0])
	h.sameTree("c-007")
	cliRecv, _, _ = h.run("recv", "--as", "c-007")
	mcpRecv, _ = h.call("spool_recv", map[string]any{"as": "c-007"})
	if cliRecv != "[]" || mcpRecv[0] != "[]" {
		t.Errorf("second recv: cli %q mcp %q, want []", cliRecv, mcpRecv[0])
	}

	// get-file
	cliDest := filepath.Join(h.cli.root, "out.txt")
	mcpDest := filepath.Join(h.mcp.root, "out.txt")
	cliGet, _, rc := h.run("get-file", put.FileID, cliDest)
	mcpGet, isErr := h.call("spool_get_file", map[string]any{"file_id": put.FileID, "dest": mcpDest})
	if rc != 0 || isErr {
		t.Fatalf("get-file: rc=%d isErr=%v content=%v", rc, isErr, mcpGet)
	}
	h.same("get-file return", cliGet, mcpGet[0])
	cb, _ := os.ReadFile(cliDest)
	mb, _ := os.ReadFile(mcpDest)
	if !bytes.Equal(cb, mb) || string(cb) != "patch-bytes\n" {
		t.Errorf("get-file bytes: cli %q mcp %q", cb, mb)
	}

	// unsigned: an agent with no key and no pin sends on both sides
	cliU, _, rc := h.run("send", "--from", "a-009", "--to", "c-007", "--task", task, "--kind", "note", "--body", "hi")
	mcpU, isErr := h.call("spool_send", map[string]any{"from": "a-009", "to": "c-007", "task_id": task, "kind": "note", "body": "hi"})
	if rc != 0 || isErr {
		t.Fatalf("unsigned send: rc=%d isErr=%v content=%v", rc, isErr, mcpU)
	}
	h.same("unsigned send return", cliU, mcpU[0])
	if !strings.Contains(cliU, `"delivery":"local"`) {
		t.Errorf("send result must carry delivery=local: %s", cliU)
	}
	h.sameTree("c-007")

	// refusal: a corrupted blob fails get-file with exit 78 == tool error
	for _, sd := range []side{h.cli, h.mcp} {
		if err := os.WriteFile(filepath.Join(sd.cfg.FilesDir(), put.FileID), []byte("rotted\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	_, cliErr, rc := h.run("get-file", put.FileID, filepath.Join(h.cli.root, "bad.txt"))
	mcpErr, isErr := h.call("spool_get_file", map[string]any{"file_id": put.FileID, "dest": filepath.Join(h.mcp.root, "bad.txt")})
	if rc != 78 {
		t.Fatalf("hash mismatch CLI exit = %d, want 78 (%s)", rc, cliErr)
	}
	if !isErr || len(mcpErr) != 1 || h.norm(mcpErr[0], h.mcp) != h.norm(cliErr+" (exit 78)", h.cli) {
		t.Errorf("hash mismatch tool result: isErr=%v content=%q, want %q", isErr, mcpErr, cliErr+" (exit 78)")
	}
}

// TestRecvMalformedIsToolError: a malformed inbox file makes the CLI print the
// good messages and exit 1 (not a refusal); the tool returns the same array
// plus the same reason, flagged as an error.
func TestRecvMalformedIsToolError(t *testing.T) {
	h := newHarness(t)
	for _, sd := range []side{h.cli, h.mcp} {
		dir := filepath.Join(sd.cfg.SpoolRoot, "c-007", "inbox")
		if err := os.MkdirAll(dir, 0o775); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, "bad.json"), []byte(`{"v":1,"not":"a message"}`), 0o664); err != nil {
			t.Fatal(err)
		}
	}
	cliOut, cliErr, rc := h.run("recv", "--as", "c-007")
	mcpOut, isErr := h.call("spool_recv", map[string]any{"as": "c-007"})
	if rc != 1 {
		t.Fatalf("malformed CLI exit = %d, want 1", rc)
	}
	if !isErr || len(mcpOut) != 2 || mcpOut[0] != cliOut || h.norm(mcpOut[1], h.mcp) != h.norm(cliErr+" (exit 1)", h.cli) {
		t.Errorf("malformed tool result: isErr=%v content=%q, want [%q %q]", isErr, mcpOut, cliOut, cliErr+" (exit 1)")
	}
}

// TestToolNamesAreCanonical: exactly the five kind-agnostic tools plus
// spool_issue (specs/039 FR-008), spool_flow (spec 130), spool_read_link /
// spool_reply (SPL-2112), spool_note_add (spec 155 2.11) and spool_topic_pdf (spec 183), no per-kind variants (Constitution VIII,
// contracts/mcp-tools.md).
func TestToolNamesAreCanonical(t *testing.T) {
	h := newHarness(t)
	res, err := h.cs.ListTools(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, tl := range res.Tools {
		got = append(got, tl.Name)
	}
	sort.Strings(got)
	want := "spool_flow,spool_get_file,spool_issue,spool_note_add,spool_put_file,spool_read_link,spool_recv,spool_reply,spool_send,spool_tail,spool_topic_pdf,spool_view"
	if strings.Join(got, ",") != want {
		t.Errorf("tools = %v, want %s", got, want)
	}
}

func keys(m map[string]string) []string {
	var k []string
	for s := range m {
		k = append(k, s)
	}
	sort.Strings(k)
	return k
}

// seated connects a client to a server seated as seat over a fresh local root.
func seated(t *testing.T, seat string) (*sdk.ClientSession, *config.Config) {
	t.Helper()
	cfg := testkit.NewConfig(t)
	ctx := context.Background()
	ct, st := sdk.NewInMemoryTransports()
	if _, err := NewServerOpts(cfg, "test", Options{Seat: seat}).Connect(ctx, st, nil); err != nil {
		t.Fatalf("server connect: %v", err)
	}
	cs, err := sdk.NewClient(&sdk.Implementation{Name: "seat", Version: "test"}, nil).Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client connect: %v", err)
	}
	t.Cleanup(func() { cs.Close() })
	return cs, cfg
}

func callText(t *testing.T, cs *sdk.ClientSession, name string, args map[string]any) (string, bool) {
	t.Helper()
	res, err := cs.CallTool(context.Background(), &sdk.CallToolParams{Name: name, Arguments: args})
	if err != nil {
		t.Fatalf("call %s: protocol error %v", name, err)
	}
	var b strings.Builder
	for _, c := range res.Content {
		if tc, ok := c.(*sdk.TextContent); ok {
			b.WriteString(tc.Text)
		}
	}
	return b.String(), res.IsError
}

// TestSeatedServerActsForItsSeatOnly: a seated server defaults from/as to its
// seat, and refuses (exit 78) a send from, or a recv of, any other agent before
// it touches a file - so an agent's tool calls reach its own inbox only.
func TestSeatedServerActsForItsSeatOnly(t *testing.T) {
	cs, cfg := seated(t, "CLE-07")
	testkit.Agents(t, cfg, "CLE-07", "CLE-08")

	// the seat writes to itself and to a neighbour (local mode)
	for _, to := range []string{"CLE-07", "CLE-08"} {
		if out, isErr := callText(t, cs, "spool_send", map[string]any{"to": to, "task_id": task, "kind": "note", "body": "to " + to}); isErr {
			t.Fatalf("seated send to %s: %s", to, out)
		}
	}
	// from defaulted to the seat
	ob, _ := filepath.Glob(filepath.Join(cfg.SpoolRoot, "CLE-07", "outbox", "*.json"))
	if len(ob) != 2 {
		t.Fatalf("seat outbox holds %d messages, want 2", len(ob))
	}

	// refusals: from / as naming another agent
	for _, c := range []struct {
		tool string
		args map[string]any
	}{
		{"spool_send", map[string]any{"from": "CLE-08", "to": "CLE-07", "task_id": task, "kind": "note", "body": "forged"}},
		{"spool_recv", map[string]any{"as": "CLE-08", "ack": true}},
	} {
		out, isErr := callText(t, cs, c.tool, c.args)
		if !isErr || !strings.Contains(out, "seated as CLE-07") || !strings.Contains(out, "(exit 78)") {
			t.Errorf("%s for another agent: isErr=%v %q, want a seat refusal with exit 78", c.tool, isErr, out)
		}
	}
	if n, _ := filepath.Glob(filepath.Join(cfg.SpoolRoot, "CLE-08", "outbox", "*.json")); len(n) != 0 {
		t.Errorf("a refused send from CLE-08 wrote %d CLE-08 outbox messages", len(n))
	}
	if n, _ := filepath.Glob(filepath.Join(cfg.SpoolRoot, "CLE-08", "inbox", "*.json")); len(n) != 1 {
		t.Errorf("a refused recv --ack of CLE-08 moved its inbox: %d left, want 1", len(n))
	}

	// recv with no as reads the seat; naming the seat itself is allowed
	for _, args := range []map[string]any{{}, {"as": "CLE-07"}} {
		out, isErr := callText(t, cs, "spool_recv", args)
		var msgs []map[string]any
		if isErr || json.Unmarshal([]byte(out), &msgs) != nil || len(msgs) != 1 || msgs[0]["to"] != "CLE-07" {
			t.Errorf("seated recv %v: isErr=%v %s, want CLE-07's one message", args, isErr, out)
		}
	}
}

// TestUnseatedServerKeepsSpec002: without a seat, from and as are still the
// caller's to name (spec 002 behaviour).
func TestUnseatedServerKeepsSpec002(t *testing.T) {
	cs, cfg := seated(t, "")
	testkit.Agents(t, cfg, "CLE-08")
	if out, isErr := callText(t, cs, "spool_send", map[string]any{"from": "GRK-03", "to": "CLE-08", "task_id": task, "kind": "note", "body": "hi"}); isErr {
		t.Fatalf("unseated send: %s", out)
	}
	if out, isErr := callText(t, cs, "spool_recv", map[string]any{"as": "CLE-08"}); isErr || !strings.Contains(out, `"from":"GRK-03"`) {
		t.Errorf("unseated recv: isErr=%v %s", isErr, out)
	}
	if _, err := os.Stat(filepath.Join(cfg.SpoolRoot, "GRK-03", "outbox")); err != nil {
		t.Errorf("unseated send wrote no GRK-03 outbox: %v", err)
	}
}

// TestSeatedIssueTool (specs/039 FR-008): spool_issue acts as the seat only,
// and issues are hub-only - a folder-mode box gets a tool error, not a file.
func TestSeatedIssueTool(t *testing.T) {
	cs, _ := seated(t, "CLE-07")
	if out, isErr := callText(t, cs, "spool_issue", map[string]any{"op": "list", "as": "CLE-08"}); !isErr || !strings.Contains(out, "seated as CLE-07") {
		t.Fatalf("other agent: %v %q", isErr, out)
	}
	if out, isErr := callText(t, cs, "spool_issue", map[string]any{"op": "list"}); !isErr || !strings.Contains(out, "hub mode") {
		t.Fatalf("folder mode: %v %q", isErr, out)
	}
}

// issueEchoHub speaks the hub handshake and answers each issue frame with
// the issue object it received, so a test sees what the tool sent.
func issueEchoHub(t *testing.T) string {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
		if err != nil {
			return
		}
		defer conn.CloseNow() //nolint:errcheck
		var f wire.Frame
		if wsjson.Write(r.Context(), conn, wire.Frame{Type: wire.TChallenge, Nonce: "nonce-nonce-nonce"}) != nil || wsjson.Read(r.Context(), conn, &f) != nil {
			return
		}
		if wsjson.Write(r.Context(), conn, wire.Frame{Type: wire.TWelcome, BoxID: f.BoxID, UploadToken: "tok",
			UploadTokenExpiresAt: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}) != nil {
			return
		}
		for wsjson.Read(r.Context(), conn, &f) == nil {
			if f.Type == wire.TIssue && wsjson.Write(r.Context(), conn, wire.Frame{Type: wire.TIssue, MsgID: f.MsgID, Issue: f.Issue}) != nil {
				return
			}
		}
	}))
	t.Cleanup(srv.Close)
	return srv.URL
}

// TestIssueToolFields (SPL-9355 P2-04, spec 135 section 14): spool_issue
// sends the 11 issue fields of its issue object to the hub as given: a value,
// "" for a field given empty, text with new lines and quotes unchanged, and
// nothing for a field not given.
func TestIssueToolFields(t *testing.T) {
	cfg := testkit.NewConfig(t)
	(&fakehub.Hub{URL: issueEchoHub(t)}).Wire(t, cfg, "box-a")
	ctx := context.Background()
	ct, st := sdk.NewInMemoryTransports()
	if _, err := NewServerOpts(cfg, "test", Options{Seat: "c-001"}).Connect(ctx, st, nil); err != nil {
		t.Fatal(err)
	}
	cs, err := sdk.NewClient(&sdk.Implementation{Name: "c1", Version: "test"}, nil).Connect(ctx, ct, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { cs.Close() })
	all := map[string]any{"attr_context": "why", "attr_scope": "", "attr_acceptance": "a\n\"b\"", "attr_anchor": "spec 135",
		"attr_type": "Feature", "dod_ac": "ac", "dod_review": "", "dod_go": "go", "dod_checks": "ci", "dod_trace": "sha", "dod_deploy": "dev prd"}
	for _, c := range []struct {
		op    string
		issue map[string]any
		want  string
	}{
		{"create", all, `{"attr_acceptance":"a\n\"b\"","attr_anchor":"spec 135","attr_context":"why","attr_scope":"","attr_type":"Feature",` +
			`"dod_ac":"ac","dod_checks":"ci","dod_deploy":"dev prd","dod_go":"go","dod_review":"","dod_trace":"sha"}`},
		{"update", map[string]any{"dod_trace": ""}, `{"dod_trace":""}`},
	} {
		if out, isErr := callText(t, cs, "spool_issue", map[string]any{"op": c.op, "ref": "SPL-3", "issue": c.issue}); isErr || out != c.want {
			t.Errorf("%s: isErr %v\n got %s\nwant %s", c.op, isErr, out, c.want)
		}
	}
}

// spool_flow (spec 130 section 5) acts as the seat only, and the Flow is
// hub-only: a folder-mode box gets a tool error.
func TestSeatedFlowTool(t *testing.T) {
	cs, _ := seated(t, "CLE-07")
	if out, isErr := callText(t, cs, "spool_flow", map[string]any{"as": "CLE-08"}); !isErr || !strings.Contains(out, "seated as CLE-07") {
		t.Fatalf("other agent: %v %q", isErr, out)
	}
	if out, isErr := callText(t, cs, "spool_flow", map[string]any{}); !isErr || !strings.Contains(out, "hub mode") {
		t.Fatalf("folder mode: %v %q", isErr, out)
	}
}

// spool_note_add (spec 155 2.11, C40) acts as the seat only: a seated server
// called with another agent's as is refused (exit 78) before anything is
// sent, and the note is hub-only: a folder-mode box gets a tool error.
func TestSeatedNoteAddTool(t *testing.T) {
	cs, _ := seated(t, "a-1")
	ask := "6f1c2b9e-3a4d-4e5f-8a7b-0c1d2e3f4a5b"
	if out, isErr := callText(t, cs, "spool_note_add", map[string]any{"as": "a-2", "ask_msg_id": ask}); !isErr ||
		!strings.Contains(out, "seated as a-1") || !strings.Contains(out, "(exit 78)") {
		t.Fatalf("other agent: %v %q", isErr, out)
	}
	if out, isErr := callText(t, cs, "spool_note_add", map[string]any{"ask_msg_id": ask, "title": "t"}); !isErr || !strings.Contains(out, "hub mode") {
		t.Fatalf("folder mode: %v %q", isErr, out)
	}
}

// TestSeatedTailOfAnUnseenTopicSaysWhy (SPL-2105): a seat in workspace t1 handed
// a topic of another workspace got an empty list, exit 0, which reads as "the
// topic has no messages". It is a tool error naming the seat and its workspace;
// a topic the seat holds messages of still lists them.
func TestSeatedTailOfAnUnseenTopicSaysWhy(t *testing.T) {
	cs, cfg := seated(t, "c-550")
	cfg.Tenant = "t1"
	testkit.Agents(t, cfg, "c-550")
	other := "e055195c-0bde-4ed5-940b-5ead053e95f2"
	out, isErr := callText(t, cs, "spool_tail", map[string]any{"task_id": other})
	for _, want := range []string{"no messages visible to c-550 in workspace t1", other, "this seat cannot read it", "(exit 1)"} {
		if !isErr || !strings.Contains(out, want) {
			t.Errorf("tail of an unseen topic: isErr=%v %q, want an error containing %q", isErr, out, want)
		}
	}
	if out, isErr := callText(t, cs, "spool_send", map[string]any{"to": "c-550", "task_id": task, "kind": "note", "body": "mine"}); isErr {
		t.Fatalf("seated send: %s", out)
	}
	if out, isErr := callText(t, cs, "spool_tail", map[string]any{"task_id": task}); isErr || !strings.Contains(out, "mine") {
		t.Errorf("tail of a held topic: isErr=%v %q, want its message", isErr, out)
	}
}

// SPL-2112: spool_read_link and spool_reply are served and say why when this
// server has no desk to read the link through (a local-mode spool, no
// --desks); a reply on an unseated server is refused before any read.
func TestReadLinkAndReplyTools(t *testing.T) {
	link := "https://csitea.example.net/t/e055195c-0bde-4ed5-940b-5ead053e95f2"
	cs, _ := seated(t, "c-700")
	out, isErr := callText(t, cs, "spool_read_link", map[string]any{"url": link})
	if !isErr || !strings.Contains(out, "no live hub desk on this box") || !strings.Contains(out, "(exit 1)") {
		t.Errorf("read_link with no desk: isErr=%v %q", isErr, out)
	}
	if out, isErr := callText(t, cs, "spool_read_link", map[string]any{"url": "not a link"}); !isErr || !strings.Contains(out, "not a discussion link") {
		t.Errorf("read_link of junk: isErr=%v %q", isErr, out)
	}
	if out, isErr := callText(t, cs, "spool_reply", map[string]any{"url": link, "body": "x"}); !isErr || !strings.Contains(out, "no live hub desk") {
		t.Errorf("reply with no desk: isErr=%v %q", isErr, out)
	}
	un, _ := seated(t, "")
	if out, isErr := callText(t, un, "spool_reply", map[string]any{"url": link, "body": "x"}); !isErr || !strings.Contains(out, "needs a seated server") {
		t.Errorf("unseated reply: isErr=%v %q", isErr, out)
	}
}

// seatAgent runs SeatCmd with the tenant and the agent appended, and a
// failing command's last lines are the error.
func TestSeatAgentRunsSeatCmd(t *testing.T) {
	dir := t.TempDir()
	rec := tools{o: Options{SeatCmd: []string{"sh", "-c", `printf '%s %s' "$1" "$2" > "$0/seat"`, dir}}}
	if err := rec.seatAgent(context.Background(), "csitea", "c-700"); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(dir + "/seat")
	if err != nil || string(got) != "csitea c-700" {
		t.Errorf("seat cmd saw %q %v, want \"csitea c-700\"", got, err)
	}
	bad := tools{o: Options{SeatCmd: []string{"sh", "-c", `echo one; echo two; echo "refused $0 $1" >&2; exit 5`}}}
	if err := bad.seatAgent(context.Background(), "csitea", "c-700"); err == nil || !strings.Contains(err.Error(), "refused csitea c-700") {
		t.Errorf("failing seat cmd: %v", err)
	}
	if d := (tools{}).desks(); d.Seat != nil {
		t.Error("a server with no SeatCmd seats agents")
	}
}

func TestScrubSpoolEnvDropsOnlySpoolVars(t *testing.T) {
	got := scrubSpoolEnv([]string{"PATH=/bin", "SPOOL_HUB_URL=https://hub.example.invalid", "HOME=/h", "SPOOL_MSG_VERSION=99", "XSPOOL_A=1"})
	want := []string{"PATH=/bin", "HOME=/h", "XSPOOL_A=1"}
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Fatalf("scrubSpoolEnv = %q, want %q", got, want)
	}
}

// TestCLISidesIgnoreCallerSpoolEnv: both CLI-spawning tests of this package
// (harness.run and TestTopicPDFToolEqualsCLI) pass while the caller's shell
// exports foreign SPOOL_* vars; on a tree without scrubSpoolEnv each fails
// with "SPOOL_MSG_VERSION 99 must be 1 or 2" (b47-01, rc01-b47.sh).
func TestCLISidesIgnoreCallerSpoolEnv(t *testing.T) {
	polluted := map[string]string{"SPOOL_HUB_URL": "https://hub.example.invalid", "SPOOL_TENANT": "t1",
		"SPOOL_DIR_LAYOUT": "flat", "SPOOL_MSG_VERSION": "99"}
	t.Run("harness_run", func(t *testing.T) {
		h := newHarness(t)
		if _, stderr, rc := h.run("send", "--from", "c-007", "--to", "c-007", "--kind", "note", "--task", task, "--body", "ctrl"); rc != 0 {
			t.Fatalf("control (caller env as is): rc=%d stderr=%q", rc, stderr)
		}
		for k, v := range polluted {
			t.Setenv(k, v)
		}
		if _, stderr, rc := h.run("send", "--from", "c-007", "--to", "c-007", "--kind", "note", "--task", task, "--body", "polluted"); rc != 0 {
			t.Fatalf("harness.run inherited caller SPOOL_* env: rc=%d stderr=%q", rc, stderr)
		}
	})
	t.Run("topic_pdf_cli", func(t *testing.T) {
		for k, v := range polluted {
			t.Setenv(k, v)
		}
		TestTopicPDFToolEqualsCLI(t)
	})
}
