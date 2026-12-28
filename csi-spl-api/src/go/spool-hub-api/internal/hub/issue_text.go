package hub

import (
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// issueText is what search, a task's scope and the /t/ links of a create read
// of an issue: its description, then the value of each of its 11 fields that
// is set (SPL-9355, spec 135 section 14.5, row P2-03b). A field nobody gave
// adds nothing, so `to be defined` is never a hit.
func issueText(i store.Issue) []string {
	out := []string{i.Description}
	for _, l := range issueFieldLines {
		if v := strings.TrimSpace(*l.of(&i.IssueFields)); v != "" && v != IssueAttrDefault {
			out = append(out, v)
		}
	}
	return out
}

// issueTextShown is the same text for a person: the description, then a
// `Name: value` line for each set field whose line there says something else.
func issueTextShown(i store.Issue) string {
	said, add := issueFieldsOf(store.Issue{Description: i.Description}), ""
	for _, l := range issueFieldLines {
		v := strings.TrimSpace(*l.of(&i.IssueFields))
		if v != "" && v != IssueAttrDefault && v != *l.of(&said) {
			add += "\n" + l.line + ": " + v
		}
	}
	if i.Description == "" || add == "" {
		return i.Description + strings.TrimPrefix(add, "\n")
	}
	return strings.TrimRight(i.Description, "\n") + "\n" + add
}
