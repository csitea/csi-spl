package hub

// The Definition of Done gate (SPL-8208, spec 135 sections 9 and 14.4, owner
// HUM-10 t1 457d4cd2 msg 864d29bd). An issue is gated when one of its six
// dod_* fields is set or its description carries a `Definition of Done:` block
// of `- <line>: <evidence>` lines. A gated issue cannot move to done while a
// field has no evidence, and no request may clear the last sign that it is
// gated. An issue with neither (filed before SPL-8208, or by a filer that
// writes none) is not gated.
// The doc: csi-spl-doc/doc/md/issue-definition-of-done.md.

import (
	"net/http"
	"regexp"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// dodLines are the six lines, in the order the block lists them: the five
// DoD criteria of SPL-8208, plus the GO (owner HUM-10, t1 feb11733 msg
// 45d260ea: "cannot be marked as done if it has not received their review
// PASS and GO and it is not deployeed").
var dodLines = []string{"AC verified", "Review passed", "GO given", "Checks green", "Traceability complete", "Deployed"}

var (
	dodHeadRx = regexp.MustCompile(`(?i)^\s*(?:#{1,6}\s*)?\**\s*definition of done\s*\**\s*:?\s*\**\s*$`)
	dodItemRx = regexp.MustCompile(`^\s*[-*]\s+(?:\[[ xX]\]\s+)?\**([^:*]+?)\**\s*:\s*(.*?)\s*$`)
)

// dodNoEvidence are the values that hold a line's place but prove nothing; a
// line that does not apply says why: `n/a (docs-only push, no deploy)`.
// A value that starts with a placeholder word (`pending review`, `none yet`)
// is no evidence either, and an `n/a` must carry its why in brackets. The
// unset value IssueAttrDefault (`to be defined`) is such a placeholder too,
// alone or first in the value (SPL-9355, spec 135 section 14.4).
var dodNoEvidence = map[string]bool{"": true, "pending": true, "-": true, "—": true, "tbd": true, "todo": true, "none": true, "n/a": true}

var dodPlaceholder = map[string]bool{"pending": true, "tbd": true, "todo": true, "none": true}

// dodNoEvidenceValue reports whether a line's value proves nothing.
func dodNoEvidenceValue(v string) bool {
	v = strings.ToLower(strings.TrimSpace(v))
	if dodNoEvidence[v] {
		return true
	}
	f := strings.Fields(v)
	if len(f) > 0 && dodPlaceholder[strings.Trim(f[0], ".,:;!?()")] {
		return true
	}
	if len(f) > 2 && strings.Trim(strings.Join(f[:3], " "), ".,:;!?()") == IssueAttrDefault {
		return true
	}
	return strings.HasPrefix(v, "n/a") && !strings.Contains(v, "(")
}

// dodBlockItems walks desc's rows (split at "\n") and gives, for each
// Definition of Done block, the row numbers of its items: the rows after its
// head, up to a row that is no item or a blank one after the first item.
func dodBlockItems(rows []string) [][]int {
	var blocks [][]int
	open := false
	for n, row := range rows {
		last := len(blocks) - 1
		switch {
		case open && strings.TrimSpace(row) == "":
			open = len(blocks[last]) == 0
		case open && dodItemRx.MatchString(row):
			blocks[last] = append(blocks[last], n)
		default:
			if open = dodHeadRx.MatchString(row); open {
				blocks = append(blocks, nil)
			}
		}
	}
	return blocks
}

// dodBlock returns the evidence of each line of the description's first
// block, keyed by the line's lower-case name, and whether it has a block.
func dodBlock(desc string) (map[string]string, bool) {
	rows := strings.Split(desc, "\n")
	blocks := dodBlockItems(rows)
	if len(blocks) == 0 {
		return nil, false
	}
	ev := map[string]string{}
	for _, n := range blocks[0] {
		m := dodItemRx.FindStringSubmatch(rows[n])
		ev[strings.ToLower(strings.TrimSpace(m[1]))] = m[2]
	}
	return ev, true
}

// dodMissing lists the lines of ev with no evidence, in block order.
func dodMissing(ev map[string]string) []string {
	var out []string
	for _, l := range dodLines {
		v, ok := ev[strings.ToLower(l)]
		if !ok || dodNoEvidenceValue(v) {
			out = append(out, l)
		}
	}
	return out
}

// dodState is i's six dod_* values as a read shows them, keyed as dodBlock
// keys them, and whether i is gated: a value is set, or the description has
// the block. The block only gates: its lines are no evidence.
func dodState(i store.Issue) (ev map[string]string, gated bool) {
	_, gated = dodBlock(i.Description)
	fs := issueFieldsOf(i)
	ev = map[string]string{}
	for _, l := range issueFieldLines {
		if strings.HasPrefix(l.name, "dod_") {
			v := *l.of(&fs)
			ev[strings.ToLower(l.line)], gated = v, gated || !issueFieldUnset(v)
		}
	}
	return ev, gated
}

// dodGate is the gate of an update that sends these fields, for
// store.IssuePatch.Gate: it judges the locked row as the patch leaves it. It
// refuses a gated issue's move to done while a value is no evidence (409
// dod_incomplete, naming the lines), and a request whose dod_* fields would
// leave a gated issue with no value and no block (409 dod_removed). An epic or
// a feature is never gated: it closes with its issues (SPL-1729).
func dodGate(sent store.IssueFieldsPatch) func(was, i store.Issue) error {
	return func(was, i store.Issue) error {
		if was.IsEpic() {
			return nil
		}
		_, had := dodState(was)
		ev, has := dodState(i)
		if had && !has {
			for n, l := range issueFieldLines {
				if strings.HasPrefix(l.name, "dod_") && sent.Values()[n] != nil {
					return &issueErr{http.StatusConflict, "dod_removed",
						"a gated issue must keep a Definition of Done value or its block; to withdraw the only evidence write \"pending\" (SPL-8208)"}
				}
			}
		}
		if i.Status != store.IssueDone || was.Status == store.IssueDone || !had && !has {
			return nil
		}
		if miss := dodMissing(ev); len(miss) > 0 {
			return &issueErr{http.StatusConflict, "dod_incomplete",
				"Definition of Done line \"" + miss[0] + "\" has no evidence; missing: " + strings.Join(miss, ", ") +
					" (SPL-8208: write each with do_spl_issue_dod, then move it to done)"}
		}
		return nil
	}
}
