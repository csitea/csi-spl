package hub

import (
	"strings"
	"testing"
)

// TestDoDBlockParseEdges: the edges of dodBlock and dodMissing, run on the
// real functions (SPL-8208). csi-spl-orc/src/bash/tests/spl-issue-dod.tst.sh
// case 10 feeds the same rows to issue-dod.py, so the hub and the orc tool
// judge a description the same way.
func TestDoDBlockParseEdges(t *testing.T) {
	full := func(deployed string) string {
		return "Context / Why: x\n\nDefinition of Done:\n- AC verified: test ok\n- Review passed: PASS 1a2b\n- GO given: GO msg 5678\n- Checks green: CI 99\n- Traceability complete: sha 1a2b cites SPL-3\n" + deployed + "\n"
	}
	cases := []struct {
		name, desc, want string // want: the missing lines joined by ",", or "noblock"
	}{
		{"exact", full("- Deployed: 1a2b served"), ""},
		{"suffix neighbour of the name", full("- Deployedx: 1a2b"), "Deployed"},
		{"prefix neighbour of the name", full("- Not Deployed: 1a2b"), "Deployed"},
		{"checkbox and bold", full("- [x] **Deployed**: 1a2b"), ""},
		{"a colon inside the evidence", full("- Deployed: dev: current; prd: current"), ""},
		{"empty value", full("- Deployed:"), "Deployed"},
		{"bare n/a", full("- Deployed: n/a"), "Deployed"},
		{"n/a with its why", full("- Deployed: n/a (docs-only push, no deploy)"), ""},
		{"n/a with no brackets", full("- Deployed: n/a docs only"), "Deployed"},
		{"placeholder word first", full("- Deployed: pending prd"), "Deployed"},
		{"placeholder with a stop", full("- Deployed: TBD."), "Deployed"},
		{"placeholder inside a word", full("- Deployed: pendingless 1a2b"), ""},
		{"to be defined, on Review passed", strings.Replace(full("- Deployed: 1a2b"), "PASS 1a2b", "to be defined", 1), "Review passed"},
		{"to be defined, in capitals", full("- Deployed: TO BE Defined"), "Deployed"},
		{"to be defined, spaces around and inside", full("- Deployed:   to  be   defined   "), "Deployed"},
		{"to be defined with a stop", full("- Deployed: (to be defined)."), "Deployed"},
		{"to be defined with text after it", full("- Deployed: to be defined: after the prd land"), "Deployed"},
		{"to be defined inside a longer word", full("- Deployed: to be definedness 1a2b"), ""},
		{"to be defined later in the line", full("- Deployed: 1a2b served, the docs path to be defined"), ""},
		{"only the first two words", full("- Deployed: to be"), ""},
		{"crlf line ends", strings.ReplaceAll(full("- Deployed: 1a2b"), "\n", "\r\n"), ""},
		{"trailing spaces", full("- Deployed: 1a2b   "), ""},
		{"markdown heading", strings.Replace(full("- Deployed: 1a2b"), "Definition of Done:", "## Definition of Done", 1), ""},
		{"head with text after it is no head", strings.Replace(full("- Deployed: 1a2b"), "Definition of Done:", "Definition of Done: see below", 1), "noblock"},
		{"head inside a sentence is no head", strings.Replace(full("- Deployed: 1a2b"), "Definition of Done:", "Our Definition of Done:", 1), "noblock"},
		{"a line after the block ends is not read", full("") + "\nlater:\n- Deployed: 1a2b\n", "Deployed"},
	}
	for _, c := range cases {
		ev, ok := dodBlock(c.desc)
		got := "noblock"
		if ok {
			got = strings.Join(dodMissing(ev), ",")
		}
		if got != c.want {
			t.Errorf("%s: missing %q, want %q", c.name, got, c.want)
		}
	}
}
