package auth

import (
	"context"
	"encoding/json"
	"strings"
)

// The Issues left panel's epic sort (spec 039 FR-014, SPL-7363, plan row
// T017d). Owner, t1 7132e969: the epics are sorted by their internal priority,
// set by dragging them ("manual"), and a sorter dialog sorts them by name,
// priority, time modified or time created (poll c0ca49e0 answer DA). Kept PER
// TENANT in the membership override (rdb 0078) as {col, dir}, the same shape as
// issues_sort. Null / never picked = the product default, manual (the drag
// order).

// IssuesEpicsSortColumns are the sorts the epic panel offers.
var IssuesEpicsSortColumns = []string{"manual", "title", "priority", "updated", "created"}

// IsIssuesEpicsSort reports whether v names a known epic sort and direction.
func IsIssuesEpicsSort(v IssuesSort) bool {
	return inList(v.Col, IssuesEpicsSortColumns) && inList(v.Dir, IssuesSortDirs)
}

// parseIssuesEpicsSort reads PUT preferences' issues_epics_sort: present =
// has, a null clears (nil). A refusal is (code, detail). DisallowUnknownFields
// keeps the stored shape to {col, dir}.
func parseIssuesEpicsSort(raw json.RawMessage) (v *IssuesSort, has bool, code, detail string) {
	s := strings.TrimSpace(string(raw))
	if s == "" {
		return nil, false, "", ""
	}
	if s == "null" {
		return nil, true, "", ""
	}
	dec := json.NewDecoder(strings.NewReader(s))
	dec.DisallowUnknownFields()
	var got IssuesSort
	if err := dec.Decode(&got); err != nil || !IsIssuesEpicsSort(got) {
		return nil, true, "unsupported_issues_epics_sort", "issues_epics_sort must be {col: one of " +
			strings.Join(IssuesEpicsSortColumns, ",") + ", dir: asc|desc}, or null"
	}
	return &got, true, "", ""
}

// issuesEpicsSort is the session human's stored epic sort for the active
// tenant, nil when unset, with no human or store. Like issuesSort it reads the
// request's overlaid snapshot, so it carries the per-tenant value.
func (h *Handler) issuesEpicsSort(ctx context.Context, s Session) *IssuesSort {
	if s.HumanID == "" || h.prefs == nil {
		return nil
	}
	if snap, ok := h.settingsSnap(ctx, s.HumanID); ok {
		return snap.IssuesEpicsSort
	}
	return nil
}
