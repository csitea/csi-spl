package hub

import (
	"context"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Every issue has an assignee, always (owner HUM-10, t1 fe1786b9, msgs
// fa1c4990 and 5eed8c23, SPL-7967): "until it has an assignee the reporter
// is the assignee", and "there must not be any unassigned issues". A create
// with none is its reporter's in the store: rdb 0395's BEFORE INSERT trigger
// issues_assignee_from_created_by (and its memory twin, store
// assigneeFromCreatedBy). The hub's part is the update: it never clears one.

// codeAssigneeRequired is the refusal of an update that clears the assignee.
const codeAssigneeRequired = "assignee_required"

// keepAssignee refuses a patch that clears a set assignee: hand the issue on
// by naming the next assignee instead. Clearing one that is already empty (a
// form that sends every field) changes nothing and is dropped from p.
func keepAssignee(ctx context.Context, is store.Issues, tenant string, number int, p *store.IssuePatch) *issueErr {
	if p.Assignee == nil || *p.Assignee != "" {
		return nil
	}
	cur, err := is.GetIssue(ctx, tenant, number)
	if ie := storeIssueErr(err); ie != nil {
		return ie
	}
	if cur.Assignee != "" {
		return &issueErr{http.StatusBadRequest, codeAssigneeRequired,
			"an issue always has an assignee: name who takes it on instead of clearing it"}
	}
	p.Assignee = nil
	return nil
}
