package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The box-local box-stats sub-verbs of spec 071 8.4.1 (SPL-6318 row T12a):
// du-cache and sample need no hub; put now takes the sample's snapshot.

func TestBoxStatsDuCacheVerb(t *testing.T) {
	cfg := testkit.NewConfig(t) // local mode: no hub
	m := t.TempDir()
	if strings.HasPrefix(m, "/home/") { // CI's TMPDIR: the walker would redact the user segment (spec 8.7.2)
		var err error
		if m, err = os.MkdirTemp("/tmp", "box-stats-du-"); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = os.RemoveAll(m) })
	}
	if err := os.MkdirAll(filepath.Join(m, "x", "a"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(m, "x", "a", "f"), []byte(strings.Repeat("x", 4096)), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("SPL_VAR_APP_DIR", t.TempDir())
	out := boxStatsDir("top-dirs.json")
	rc, stdout, errOut := capture(t, "", func() int { return cmdBoxStats(cfg, []string{"du-cache", "--mount", m}) })
	if rc != 0 || strings.TrimSpace(stdout) != "walked" {
		t.Fatalf("du-cache: rc %d %q %q", rc, stdout, errOut)
	}
	raw, err := os.ReadFile(out)
	var top struct {
		TopDirs []store.BoxDir `json:"top_dirs"`
	}
	if err != nil || json.Unmarshal(raw, &top) != nil || len(top.TopDirs) != 1 || top.TopDirs[0].Path != filepath.Join(m, "x", "a") {
		t.Fatalf("top-dirs.json %s (%v)", raw, err)
	}
	rc, stdout, _ = capture(t, "", func() int {
		return cmdBoxStats(cfg, []string{"du-cache", "--mount", m, "--max-age", "1h", "--lock-nonblock"})
	})
	if rc != 0 || strings.TrimSpace(stdout) != "fresh" {
		t.Errorf("--max-age 1h: rc %d %q, want fresh", rc, stdout)
	}
	rc, stdout, _ = capture(t, "", func() int {
		return cmdBoxStats(cfg, []string{"du-cache", "--mount", m, "--max-age", "1h", "--force", "--timeout", "10s", "--bucket-timeout", "1s"})
	})
	if rc != 0 || strings.TrimSpace(stdout) != "walked" {
		t.Errorf("--force: rc %d %q, want walked", rc, stdout)
	}
}

func TestBoxStatsDuCacheRefusals(t *testing.T) {
	cfg := testkit.NewConfig(t)
	t.Setenv("SPL_VAR_APP_DIR", "")
	for _, c := range []struct {
		name string
		args []string
		want string
	}{
		{"no out", []string{"du-cache"}, "--out is required"},
		{"bad flag", []string{"du-cache", "--x"}, "flag provided but not defined"},
		{"unopenable lock", []string{"du-cache", "--out", filepath.Join(t.TempDir(), "t.json"), "--lock", "/nonexistent/dir/du.lock", "--mount", "/nonexistent"}, "du-cache:"},
		{"sample bad flag", []string{"sample", "--x"}, "flag provided but not defined"},
	} {
		rc, _, errOut := capture(t, "", func() int { return cmdBoxStats(cfg, c.args) })
		if rc != 1 || !strings.Contains(errOut, c.want) {
			t.Errorf("%s: rc %d %q, want 1 naming %q", c.name, rc, errOut, c.want)
		}
	}
}

// TestBoxStatsSampleVerb reads the live box (Linux /proc and df) with a du
// cache, and checks the object is one put takes.
func TestBoxStatsSampleVerb(t *testing.T) {
	if _, err := os.Stat("/proc/loadavg"); err != nil {
		t.Skip("no /proc on this OS")
	}
	cfg := testkit.NewConfig(t)
	top := filepath.Join(t.TempDir(), "top-dirs.json")
	body := `{"top_dirs":[{"path":"/var/log","mount":"/","size_kb":42}],"top_dirs_at":"2026-11-28T10:00:00Z","top_dirs_partial":true}`
	if err := os.WriteFile(top, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	rc, stdout, errOut := capture(t, "", func() int {
		return cmdBoxStats(cfg, []string{"sample", "--box", "box-a", "--top-dirs", top, "--agents-live", "3"})
	})
	if rc != 0 {
		t.Fatalf("sample: rc %d %q", rc, errOut)
	}
	var got boxStatsSampleJSON
	dec := json.NewDecoder(strings.NewReader(stdout))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&got); err != nil || store.CheckBoxStat(got.BoxStat) != "" || got.AgentsLive != 3 || got.Box != "box-a" {
		t.Fatalf("sample %s: %v %q", stdout, err, store.CheckBoxStat(got.BoxStat))
	}
	if got.Snapshot != nil && (len(got.Snapshot.TopDirs) != 1 || !got.Snapshot.TopDirsPartial || got.Snapshot.TopDirsAt == nil) {
		t.Errorf("the du cache is not on the snapshot: %s", stdout)
	}
}

func TestBoxStatsPutSnapshot(t *testing.T) {
	h := newScriptHub(t, laneAnswer(map[string]string{"box_stats_put": `{"ok":true}`}), nil)
	cfg := hubCfg(t, h.URL)
	good := `{"box":"box-a","cpus":1,"snapshot":{"at":"0001-01-01T00:00:00Z","cpu_user_pct":1,"cpu_sys_pct":1,"cpu_iowait_pct":0,"tasks_threads":9,"top_dirs":[{"path":"/var","mount":"/","size_kb":1}]}}`
	if rc, stdout, errOut := capture(t, good, func() int { return cmdBoxStats(cfg, []string{"put", "--json", "-"}) }); rc != 0 || !strings.Contains(stdout, "ok") {
		t.Errorf("put with a snapshot: rc %d %q %q", rc, stdout, errOut)
	}
	bad := strings.Replace(good, `"cpu_user_pct":1`, `"cpu_user_pct":200`, 1)
	if rc, _, errOut := capture(t, bad, func() int { return cmdBoxStats(cfg, []string{"put", "--json", "-"}) }); rc != 1 || !strings.Contains(errOut, "put: snapshot:") {
		t.Errorf("put with a bad snapshot: rc %d %q", rc, errOut)
	}
}

// TestBoxStatsPutLaneUsage: put sends what each lane used as it was sampled
// (spec 199 row B3, SPL-7152), an empty list included.
func TestBoxStatsPutLaneUsage(t *testing.T) {
	for _, lanes := range []string{`[{"agent_id":"c-100","cpu_cores":0.5,"rss_kb":2,"swap_kb":3}]`, `[]`} {
		sent := ""
		answer := laneAnswer(map[string]string{"box_stats_put": `{"ok":true}`})
		h := newScriptHub(t, func(f wire.Frame) []wire.Frame { sent = string(f.Lane); return answer(f) }, nil)
		in := `{"box":"box-a","cpus":1,"lane_usage":` + lanes + `}`
		rc, _, errOut := capture(t, in, func() int { return cmdBoxStats(hubCfg(t, h.URL), []string{"put", "--json", "-"}) })
		if rc != 0 || !strings.Contains(sent, `"lane_usage":`+lanes) {
			t.Errorf("put %s: rc %d %q, sent %s", in, rc, errOut, sent)
		}
	}
}
