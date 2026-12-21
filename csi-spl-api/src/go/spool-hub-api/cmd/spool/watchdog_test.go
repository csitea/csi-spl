package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wdgather"
)

// TestWatchdogVerb: the probe line the bash loop reads, a gather that
// writes an agent's ctx dir, and each refusal (SPL-8806).
func TestWatchdogVerb(t *testing.T) {
	if rc, out, _ := captureRun(t, []string{"watchdog", "probe"}); rc != 0 || out != wdgather.Protocol+"\n" {
		t.Fatalf("probe: rc %d out %q", rc, out)
	}
	d := t.TempDir()
	tick, ctx := filepath.Join(d, "tick"), filepath.Join(d, "ctx")
	if err := os.MkdirAll(tick, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tick, "agents"), []byte("c-901\t-\t-\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	ok := []string{"watchdog", "gather", "--tick", tick, "--ctx-root", ctx, "--spool-root", d, "--now", "42", "--gate-re", "git push"}
	if rc, _, errOut := captureRun(t, ok); rc != 0 {
		t.Fatalf("gather: rc %d: %s", rc, errOut)
	}
	if b, err := os.ReadFile(filepath.Join(ctx, "c-901", ".go")); err != nil || string(b) != "42\n" {
		t.Fatalf("gather wrote .go %q (%v)", b, err)
	}
	for _, c := range []struct {
		args []string
		want string
	}{
		{[]string{"watchdog"}, "usage: spool watchdog"},
		{[]string{"watchdog", "nosuch"}, `unknown sub-verb "nosuch"`},
		{[]string{"watchdog", "gather", "--tick", tick}, "are required"},
		{append(ok[:len(ok)-1:len(ok)-1], "(unclosed"), "--gate-re"},
		{[]string{"watchdog", "gather", "--tick", filepath.Join(d, "none"), "--ctx-root", ctx, "--spool-root", d, "--now", "1"}, "watchdog gather:"},
		{[]string{"watchdog", "gather", "--nosuch"}, "flag provided but not defined"},
	} {
		rc, _, errOut := captureRun(t, c.args)
		if rc == 0 || !strings.Contains(errOut, c.want) {
			t.Errorf("%v: rc %d stderr %q, want a refusal naming %q", c.args, rc, errOut, c.want)
		}
	}
}
