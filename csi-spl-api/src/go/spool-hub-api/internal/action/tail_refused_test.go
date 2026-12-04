package action

// SPL-7230: a message this box gave up on (.hub/rejected/) shows as refused
// on the human tail and leaves the --json tail; one the hub has not answered
// keeps today's line.

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
)

// trReject files msgID in rejected/ as hubclient's reject does; reason ""
// writes no .reason beside it.
func trReject(t *testing.T, cfg *config.Config, msgID, reason string) {
	t.Helper()
	dir := filepath.Join(cfg.HubDir(), "rejected")
	if err := os.MkdirAll(dir, 0o775); err != nil {
		t.Fatal(err)
	}
	p := filepath.Join(dir, "20261202T185000Z--"+msgID+".json")
	if err := os.WriteFile(p, []byte("{}\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if reason != "" {
		if err := os.WriteFile(p+".reason", []byte(reason+"\n"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
}

func TestTailMarksRefusedMessages(t *testing.T) {
	cfg := testkit.NewConfig(t)
	testkit.Agents(t, cfg, "CLE-2")
	send := func(body, task string) SendResult {
		r, err := Send(cfg, SendArgs{From: "CLE-1", To: "CLE-2", Kind: "result", Body: body, TaskID: task})
		if err != nil {
			t.Fatal(err)
		}
		return r
	}
	stored := send("stored", "")
	dup := send("dup", stored.TaskID)
	local := send("local", stored.TaskID)
	trReject(t, cfg, dup.MsgID, `{"at":"2026-12-02T18:50:00Z","status":409,"token":"duplicate_to_human","error":"hub refused"}`)
	trReject(t, cfg, local.MsgID, "")

	human, err := Tail(cfg, "", stored.TaskID, false)
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"[result]  stored\n", "[result]  REFUSED duplicate_to_human: dup\n", "[result]  REFUSED local: local\n"} {
		if !strings.Contains(human, want) {
			t.Errorf("human tail lacks %q:\n%s", want, human)
		}
	}
	if strings.Contains(human, "REFUSED duplicate_to_human: stored") || strings.Count(human, "REFUSED") != 2 {
		t.Errorf("want exactly the two refused lines marked:\n%s", human)
	}

	js, err := Tail(cfg, "", stored.TaskID, true)
	if err != nil {
		t.Fatal(err)
	}
	if n := strings.Count(js, "\n"); n != 1 || !strings.Contains(js, `"body":"stored"`) {
		t.Errorf("--json tail: %d lines, want the stored one only:\n%s", n, js)
	}
}
