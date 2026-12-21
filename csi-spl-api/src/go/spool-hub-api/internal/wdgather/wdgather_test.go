package wdgather

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

const now = int64(1800000000)

// fixture lays out a tick dir, a spool root and a proc root for three
// agents: c-901 (pid and pane), c-902 (a pane only), c-903 (neither).
func fixture(t *testing.T) Opts {
	t.Helper()
	d := t.TempDir()
	o := Opts{Tick: filepath.Join(d, "tick"), CtxRoot: filepath.Join(d, "ctx"), SpoolRoot: filepath.Join(d, "spool"),
		ProcRoot: filepath.Join(d, "proc"), Now: now, GateRE: regexp.MustCompile(`do_check_pre_push|git push`)}
	put(t, o.Tick, "agents", "c-901\t4001\t%1\nc-902\t-\t%2\nc-903\t-\t-\nBAD ID\t1\t%9\nshort\n")
	put(t, o.Tick, "ps", "5001 1 3600 sh\n4001 5001 3600 claude\n6001 4001 30 bash\n6002 6001 10 git\n7001 1 5 cron\n")
	put(t, o.Tick, "panes", "%1\t5001\t$1\tc-901@box1\tclaude\t@1\n%2\t5002\t$2\tc-902\tbash\t@2\n%1\t5001\t$1\tdup\tzsh\t@1\n")
	put(t, o.Tick, "clients", fmt.Sprintf("$1 %d @1\n$1 %d @7\n$2 %d\n", now-40, now-5, now-9))
	s := o.SpoolRoot
	put(t, s, "registry.tsv", "c-901\tclaude\t%1\t/nonexistent/c-901\nc-902\tbash\t\t"+d+"\n")
	put(t, s, "peer/seats", "# seats\nc-903 orch\n")
	put(t, s, "peer/c-903/held", "job-1\n")
	put(t, s, "c-901/heartbeat.json", `{"id":"c-901","pid":4001,"state":"idle"}`)
	put(t, s, "c-902/heartbeat.json", `{"id":"c-902","pid":"9"}`)
	put(t, s, "c-901/heartbeat.log", strings.Repeat("beat\n", 230))
	put(t, s, "c-901/lifetime/input.log", "one\ntwo")
	put(t, s, "c-901/lifetime/done", "")
	put(t, s, "c-901/lifetime/session.json", `{"started":"2027-01-15T07:00:00.5+02:00"}`)
	put(t, s, "c-902/lifetime/session.json", `{"started":"2027-01-15 07:00:00 UTC"}`)
	put(t, s, "c-903/lifetime/session.json", `not json`)
	put(t, s, "c-901/inbox/a.json", `{"kind":"task","from":"c-001"}`)
	put(t, s, "c-901/inbox/b.json", `{"kind":null,"from":" c 0 0 2 "}`)
	put(t, s, "c-901/inbox/c.json", `[1]`)
	put(t, s, "c-901/inbox/d.txt", `{}`)
	put(t, s, ".poke-lock/pane-_1.last", "123\n")
	put(t, o.ProcRoot, "6001/cmdline", "bash\x00./run\x00-a\x00do_check_pre_push\x00")
	put(t, o.ProcRoot, "6002/cmdline", "git\x00push\x00")
	return o
}

func put(t *testing.T, dir, name, data string) {
	t.Helper()
	p := filepath.Join(dir, name)
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(data), 0o644); err != nil {
		t.Fatal(err)
	}
}

func read(t *testing.T, o Opts, id, name string) (string, bool) {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(o.CtxRoot, id, name))
	return string(b), err == nil
}

func TestRunWritesTheBashFiles(t *testing.T) {
	o := fixture(t)
	if err := Run(o); err != nil {
		t.Fatal(err)
	}
	want := map[string]map[string]string{
		"c-901": {"now": "1800000000\n", ".go": "1800000000\n", "input_log": "one\ntwo", "proc_age": "3600\n",
			"proc_comm": "claude\n", "proc_pane": "%1\n", "gate": "6001 bash ./run -a do_check_pre_push\n",
			"fg": "claude\nzsh\n", "tree": "bash\nclaude\ngit\nsh\n", "client_age": "40\n", "last_poke": "123\n",
			"registry_open": "%1\n", ".rundir_check": "/nonexistent/c-901\n", "session_start": "1799989200\n",
			"inbox": "", "heartbeat": `{"id":"c-901","pid":4001,"state":"idle"}`},
		"c-902": {"fg": "bash\n", "client_age": "9\n", "registry_open": "-\n", ".started": "2027-01-15 07:00:00 UTC\n"},
		"c-903": {"seat": "c-903\n", "held": "job-1\n", "registry_open": "", "inbox": ""},
	}
	for id, files := range want {
		for name, w := range files {
			got, ok := read(t, o, id, name)
			if name == "inbox" {
				continue
			}
			if !ok || got != w {
				t.Errorf("%s/%s = %q (exists %v), want %q", id, name, got, ok, w)
			}
		}
	}
	hb, _ := read(t, o, "c-901", "hblog")
	if n := strings.Count(hb, "\n"); n != 200 {
		t.Errorf("c-901/hblog has %d lines, want 200", n)
	}
	for id, absent := range map[string][]string{"c-901": {"done-x", "seat", "held"}, "c-902": {"heartbeat", "proc_age", "gate", ".rundir_check"},
		"c-903": {"fg", "proc_comm", "tree", "hblog"}} {
		for _, name := range absent {
			if _, ok := read(t, o, id, name); ok {
				t.Errorf("%s/%s written, want absent", id, name)
			}
		}
	}
	if _, err := os.Stat(filepath.Join(o.CtxRoot, "BAD ID")); err == nil {
		t.Error("an agent id that is no id got a ctx dir")
	}
}

func TestInboxLinesAndDone(t *testing.T) {
	o := fixture(t)
	if err := Run(o); err != nil {
		t.Fatal(err)
	}
	got, _ := read(t, o, "c-901", "inbox")
	for _, w := range []string{" a.json task c-001\n", " b.json - c002\n", " c.json - -\n"} {
		if !strings.Contains(got, w) {
			t.Errorf("inbox %q lacks %q", got, w)
		}
	}
	if strings.Contains(got, "d.txt") {
		t.Errorf("inbox lists a non-json file: %q", got)
	}
	st, _ := os.Stat(filepath.Join(o.SpoolRoot, "c-901/lifetime/done"))
	if d, _ := read(t, o, "c-901", "done"); d != fmt.Sprintf("%d\n", st.ModTime().Unix()) {
		t.Errorf("done = %q", d)
	}
	if Inbox(filepath.Join(o.SpoolRoot, "nope")) != "" {
		t.Error("a missing inbox is not empty")
	}
}

func TestRunErrors(t *testing.T) {
	o := fixture(t)
	o.Tick = filepath.Join(o.Tick, "missing")
	if err := Run(o); err == nil {
		t.Error("no agents file: no error")
	}
	o = fixture(t)
	put(t, filepath.Dir(o.CtxRoot), "ctxfile", "x")
	o.CtxRoot = filepath.Join(filepath.Dir(o.CtxRoot), "ctxfile")
	if err := Run(o); err == nil || !strings.Contains(err.Error(), "c-901") {
		t.Errorf("a ctx root that is a file: err %v, want one naming c-901", err)
	}
}

func TestGateOffAndUnread(t *testing.T) {
	o := fixture(t)
	o.GateRE = nil
	if err := Run(o); err != nil {
		t.Fatal(err)
	}
	if g, ok := read(t, o, "c-901", "gate"); !ok || g != "" {
		t.Errorf("no gate regex: gate = %q (exists %v), want an empty file", g, ok)
	}
	o = fixture(t)
	o.GateRE = regexp.MustCompile(`git push`)
	if err := os.Remove(filepath.Join(o.ProcRoot, "6001/cmdline")); err != nil {
		t.Fatal(err)
	}
	if err := Run(o); err != nil {
		t.Fatal(err)
	}
	if g, _ := read(t, o, "c-901", "gate"); g != "6002 git push\n" {
		t.Errorf("gate = %q, want the grandchild past an unreadable cmdline", g)
	}
	if cut("ab€cd", 3) != "ab€" || cut("ab", 3) != "ab" {
		t.Error("cut counts bytes, not characters")
	}
}

func TestTail(t *testing.T) {
	d := t.TempDir()
	var b strings.Builder
	for i := 0; i < 5000; i++ {
		fmt.Fprintf(&b, "line %05d %s\n", i, strings.Repeat("x", 40))
	}
	big := b.String() + "partial"
	put(t, d, "big", big)
	got := tail(filepath.Join(d, "big"), 200)
	ls := strings.Split(got, "\n")
	if len(ls) != 200 || ls[199] != "partial" || !strings.HasPrefix(ls[0], "line 04801 ") {
		t.Errorf("tail: %d lines, first %q, last %q", len(ls), ls[0], ls[len(ls)-1])
	}
	put(t, d, "small", "a\nb\n")
	if tail(filepath.Join(d, "small"), 50) != "a\nb\n" || tail(filepath.Join(d, "none"), 5) != "" ||
		tail(filepath.Join(d, "small"), 1) != "b\n" {
		t.Error("tail of a short, a missing or a one-line ask")
	}
	if tail(d, 5) != "" {
		t.Error("tail of a directory is not empty")
	}
	if lastLines("", 3) != "" || dash("-") != "" || dash("x") != "x" {
		t.Error("lastLines / dash")
	}
}

func TestSessionStartedForms(t *testing.T) {
	d := t.TempDir()
	for body, want := range map[string]string{`{"started":null}`: "", `{"started":false}`: "", `{}`: "",
		`{"started":12}`: "12", `{"started":"x"}`: "x", `[`: ""} {
		put(t, d, "s.json", body)
		if got := sessionStarted(filepath.Join(d, "s.json")); got != want {
			t.Errorf("%s: started %q, want %q", body, got, want)
		}
	}
	if sessionStarted(filepath.Join(d, "none")) != "" {
		t.Error("a missing session.json has a start")
	}
	w := &writer{dir: t.TempDir()}
	lt := filepath.Join(d, "lt")
	put(t, lt, "session.json", `{"started":"2027-01-15T07:00:00Z"}`)
	put(t, lt, "rebirth", "")
	if err := os.Chtimes(filepath.Join(lt, "rebirth"), time.Unix(now-7, 0), time.Unix(now-7, 0)); err != nil {
		t.Fatal(err)
	}
	lifetime(lt, w)
	if b, _ := os.ReadFile(filepath.Join(w.dir, "rebirth")); string(b) != fmt.Sprintf("%d\n", now-7) {
		t.Errorf("rebirth = %q", b)
	}
	if b, _ := os.ReadFile(filepath.Join(w.dir, "session_start")); string(b) != "1799996400\n" {
		t.Errorf("session_start = %q", b)
	}
	if heartbeatOwn(filepath.Join(d, "none"), "c-1", "1") || heartbeatOwn(filepath.Join(lt, "session.json"), "c-1", "1") {
		t.Error("heartbeatOwn of a missing or a foreign file")
	}
	put(t, d, "hb", `[1]`)
	if heartbeatOwn(filepath.Join(d, "hb"), "c-1", "1") {
		t.Error("heartbeatOwn of a non-object")
	}
}
