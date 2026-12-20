package auth

import (
	"context"
	"encoding/json"
	"strings"
)

// The Issues sheet's column order (SPL-8734, spec 039 "Column order"). Owner
// HUM-10, t1 a2e64d82 msg 8b531f7e: "The users should be able to create a
// personalized view here ... by being able to drag the ordre of the columns
// and each time after the dragging when the user accesses it the last order
// whould be the current one". Kept PER TENANT in the membership override
// (rdb 0078, like issues_sort): no humans column, no DDL. Null / never
// dragged = the sheet's own order. Key stays the first column (it is the
// sheet's frozen column and holds the row boxes), so it is never listed.

// IssuesColOrderColumns are the sheet columns that move, in the sheet's
// default order (the WUI's ISSUES_COL_ORDER_COLS; tests/unit pins the two
// lists equal).
var IssuesColOrderColumns = []string{"title", "status", "priority", "level", "assignee", "reviewer", "label", "deadline", "updated"}

const issuesColOrderHint = "issues_col_order must be an array of distinct columns of title,status,priority,level,assignee,reviewer,label,deadline,updated, or null"

// IsIssuesColOrder reports whether order is 1..len(IssuesColOrderColumns)
// distinct movable columns. A partial list is valid: the WUI places a column
// it does not name after the named ones, in the default order.
func IsIssuesColOrder(order []string) bool {
	if len(order) == 0 || len(order) > len(IssuesColOrderColumns) {
		return false
	}
	seen := make(map[string]bool, len(order))
	for _, c := range order {
		if seen[c] || !inList(c, IssuesColOrderColumns) {
			return false
		}
		seen[c] = true
	}
	return true
}

// parseIssuesColOrder reads PUT preferences' issues_col_order: an array sets
// it, null clears it (back to the default order). A refusal is (code, detail).
func parseIssuesColOrder(raw json.RawMessage) (v []string, has bool, code, detail string) {
	s := strings.TrimSpace(string(raw))
	if s == "" {
		return nil, false, "", ""
	}
	if s == "null" {
		return nil, true, "", ""
	}
	var order []string
	if json.Unmarshal(raw, &order) != nil || !IsIssuesColOrder(order) {
		return nil, true, "unsupported_issues_col_order", issuesColOrderHint
	}
	return order, true, "", ""
}

// issuesColOrder is the session human's column order for the active tenant,
// nil when never dragged. It reads the overlaid snapshot, like awaitAnims.
func (h *Handler) issuesColOrder(ctx context.Context, s Session) []string {
	if s.HumanID == "" || h.prefs == nil {
		return nil
	}
	if snap, ok := h.settingsSnap(ctx, s.HumanID); ok && snap.IssuesColOrder != nil {
		return append([]string(nil), snap.IssuesColOrder...)
	}
	return nil
}
