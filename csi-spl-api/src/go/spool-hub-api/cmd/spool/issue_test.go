package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

// TestParseIssueArgs pins what `spool issue` sends the hub for each op and
// flag shape: the IssueArgs as JSON, or the error.
func TestParseIssueArgs(t *testing.T) {
	dir := t.TempDir()
	desc := filepath.Join(dir, "desc.md")
	if err := os.WriteFile(desc, []byte("## from a file\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		op   string
		args []string
		want string
	}{
		{"list", []string{"--as", "CLE-1"}, `{"op":"list","as":"CLE-1"}`},
		{"list", []string{"--as", "CLE-1", "--status", "wip,qas", "--priority", "1,2", "--level", "2", "--assignee", "me", "--label", "bug",
			"--deadline-before", "2026-10-01T00:00:00Z", "--deadline-after", "2026-09-01T00:00:00Z", "--sort", "deadline",
			"--epic", "SPL-1", "--kind", "epic", "--parent", "SPL-3"},
			`{"op":"list","as":"CLE-1","query":"assignee=me\u0026deadline_after=2026-09-01T00%3A00%3A00Z\u0026deadline_before=2026-10-01T00%3A00%3A00Z\u0026epic=SPL-1\u0026kind=epic\u0026label=bug\u0026level=2\u0026parent=SPL-3\u0026priority=1%2C2\u0026sort=deadline\u0026status=wip%2Cqas"}`},
		{"list", []string{"--as", "CLE-1", "--labels", "x", "--title", "ignored"}, `{"op":"list","as":"CLE-1"}`},
		{"get", []string{"--as", "CLE-1", "--ref", "SPL-3"}, `{"op":"get","as":"CLE-1","ref":"SPL-3"}`},
		{"create", []string{"--as", "CLE-1", "--title", "T", "--epic", "SPL-1"}, `{"op":"create","as":"CLE-1","issue":{"epic":"SPL-1","title":"T"}}`},
		{"create", []string{"--as", "CLE-1", "--title", "T", "--parent", "SPL-3", "--description", "D", "--status", "wip",
			"--priority", "2", "--level", "3", "--assignee", "HUM-1", "--labels", " a, ,b ", "--deadline", "2026-10-01T15:00:00Z", "--kind", "issue"},
			`{"op":"create","as":"CLE-1","issue":{"assignee":"HUM-1","deadline":"2026-10-01T15:00:00Z","description":"D","kind":"issue","labels":["a","b"],"level":3,"parent":"SPL-3","priority":2,"status":"wip","title":"T"}}`},
		{"create", []string{"--as", "CLE-1", "--title", "T", "--kind", "epic", "--description-file", desc},
			`{"op":"create","as":"CLE-1","issue":{"description":"## from a file\n","kind":"epic","title":"T"}}`},
		{"update", []string{"--as", "CLE-1", "--ref", "SPL-3", "--deadline", "", "--labels", ""},
			`{"op":"update","as":"CLE-1","ref":"SPL-3","issue":{"deadline":"","labels":[]}}`},
		{"update", []string{"--as", "CLE-1", "--ref", "SPL-3"}, `{"op":"update","as":"CLE-1","ref":"SPL-3","issue":{}}`},
		// SPL-1643: --cascade confirms closing an epic with open issues; the control above sends none.
		{"update", []string{"--as", "CLE-1", "--ref", "SPL-3", "--status", "done", "--cascade"},
			`{"op":"update","as":"CLE-1","ref":"SPL-3","issue":{"cascade":true,"status":"done"}}`},
		{"create", []string{"--as", "CLE-1", "--title", "T", "--cascade"}, `{"op":"create","as":"CLE-1","issue":{"title":"T"}}`},
		{"update", []string{"--as", "CLE-1", "--ref", "SPL-3", "--priority", "high"}, `error: --priority must be a number`},
		{"update", []string{"--as", "CLE-1", "--ref", "SPL-3", "--level", "x"}, `error: --level must be a number`},
		{"create", []string{"--as", "CLE-1", "--description-file", filepath.Join(dir, "missing")}, `error: open ` + filepath.Join(dir, "missing") + `: no such file or directory`},
		{"comment", []string{"--as", "CLE-1", "--ref", "SPL-3", "--body", "hi"}, `{"op":"comment","as":"CLE-1","ref":"SPL-3","body":"hi"}`},
		{"comment", []string{"--as", "CLE-1", "--ref", "SPL-3", "--body", "hi", "--body-file", desc}, `{"op":"comment","as":"CLE-1","ref":"SPL-3","body":"## from a file\n"}`},
		{"comment", []string{"--as", "CLE-1", "--body-file", filepath.Join(dir, "missing")}, `error: open ` + filepath.Join(dir, "missing") + `: no such file or directory`},
		{"label", []string{"--as", "CLE-1", "--name", "perf", "--color", "#ff0000"}, `{"op":"label","as":"CLE-1","issue":{"color":"#ff0000","name":"perf"}}`},
		{"label", []string{"--as", "CLE-1"}, `{"op":"label","as":"CLE-1","issue":{"color":"","name":""}}`},
		{"list", []string{"--as", "CLE-1", "--status", "done", "--limit", "100", "--cursor", "p2"},
			`{"op":"list","as":"CLE-1","query":"cursor=p2\u0026limit=100\u0026status=done"}`},
		// SPL-6895: paused is sent as onhold, in a list filter and in an update; the other names pass as they are
		{"list", []string{"--as", "CLE-1", "--status", "wip,paused"}, `{"op":"list","as":"CLE-1","query":"status=wip%2Conhold"}`},
		{"update", []string{"--as", "CLE-1", "--ref", "SPL-3", "--status", "paused"}, `{"op":"update","as":"CLE-1","ref":"SPL-3","issue":{"status":"onhold"}}`},
		{"archive", []string{"--as", "CLE-1", "--ref", "SPL-3"}, `{"op":"archive","as":"CLE-1","ref":"SPL-3"}`},
		{"archive", []string{"--as", "CLE-1", "--ref", "SPL-3", "--cascade"}, `{"op":"archive","as":"CLE-1","ref":"SPL-3","query":"cascade=1"}`},
		{"unarchive", []string{"--as", "CLE-1", "--ref", "SPL-3"}, `{"op":"unarchive","as":"CLE-1","ref":"SPL-3"}`},
		{"unarchive", []string{"--as", "CLE-1", "--ref", "SPL-3", "--cascade"}, `{"op":"unarchive","as":"CLE-1","ref":"SPL-3","query":"cascade=1"}`},
		{"archive", []string{"--as", "CLE-1"}, `error: --ref is required`},
		{"frobnicate", []string{"--as", "CLE-1", "--ref", "SPL-3"}, `{"op":"frobnicate","as":"CLE-1","ref":"SPL-3"}`},
		// SPL-7177: --reviewer sets, clears ("") and filters (none = no reviewer)
		{"create", []string{"--as", "c-001", "--title", "T", "--epic", "SPL-1", "--reviewer", "a-336@box-a"},
			`{"op":"create","as":"c-001","issue":{"epic":"SPL-1","reviewer":"a-336@box-a","title":"T"}}`},
		{"update", []string{"--as", "c-001", "--ref", "SPL-3", "--reviewer", "HUM-10"}, `{"op":"update","as":"c-001","ref":"SPL-3","issue":{"reviewer":"HUM-10"}}`}, // SPL-9229
		{"update", []string{"--as", "c-001", "--ref", "SPL-3", "--reviewer", ""}, `{"op":"update","as":"c-001","ref":"SPL-3","issue":{"reviewer":""}}`},
		{"list", []string{"--as", "c-001", "--reviewer", "a-336,none"}, `{"op":"list","as":"c-001","query":"reviewer=a-336%2Cnone"}`},
		// SPL-8233: list --discussion is the hub's ?discussion= filter (the issues one topic links)
		{"list", []string{"--as", "c-001", "--discussion", "feb11733-ec39-490e-a4eb-5ad415c24658", "--status", "done"},
			`{"op":"list","as":"c-001","query":"discussion=feb11733-ec39-490e-a4eb-5ad415c24658\u0026status=done"}`},
		// SPL-9355 P2-04: the 11 issue fields of spec 135 section 14.1; each flag gives its field, an empty one gives "",
		// a flag not given is not sent, text with new lines and quotes is sent as it is.
		{"create", []string{"--as", "c-001", "--title", "T", "--context", "why", "--scope", "in, not out", "--acceptance", "a\n\"b\"",
			"--anchor", "spec 135", "--type", "Feature", "--dod-ac", "ac", "--dod-review", "R7 PASS", "--dod-go", "go",
			"--dod-checks", "ci", "--dod-trace", "sha", "--dod-deploy", "dev prd"},
			`{"op":"create","as":"c-001","issue":{"attr_acceptance":"a\n\"b\"","attr_anchor":"spec 135","attr_context":"why","attr_scope":"in, not out","attr_type":"Feature","dod_ac":"ac","dod_checks":"ci","dod_deploy":"dev prd","dod_go":"go","dod_review":"R7 PASS","dod_trace":"sha","title":"T"}}`},
		{"update", []string{"--as", "c-001", "--ref", "SPL-3", "--context", "", "--scope", "", "--acceptance", "", "--anchor", "", "--type", "",
			"--dod-ac", "", "--dod-review", "", "--dod-go", "", "--dod-checks", "", "--dod-trace", "", "--dod-deploy", ""},
			`{"op":"update","as":"c-001","ref":"SPL-3","issue":{"attr_acceptance":"","attr_anchor":"","attr_context":"","attr_scope":"","attr_type":"","dod_ac":"","dod_checks":"","dod_deploy":"","dod_go":"","dod_review":"","dod_trace":""}}`},
		{"update", []string{"--as", "c-001", "--ref", "SPL-3", "--dod-review", "R7 PASS a-1 msg 1a2b3c4d"},
			`{"op":"update","as":"c-001","ref":"SPL-3","issue":{"dod_review":"R7 PASS a-1 msg 1a2b3c4d"}}`},
		{"list", []string{"--nope"}, `error: bad flags`},
	}
	for _, c := range cases {
		in, err := parseIssueArgs(c.op, c.args)
		got := ""
		if err != nil {
			got = "error: " + err.Error()
		} else {
			b, jerr := json.Marshal(in)
			if jerr != nil {
				t.Fatal(jerr)
			}
			got = string(b)
		}
		if got != c.want {
			t.Errorf("%s %q:\n got %s\nwant %s", c.op, c.args, got, c.want)
		}
	}
}
