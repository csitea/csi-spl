package hub

import (
	"context"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Every issue has an assignee, always (owner HUM-10, t1 fe1786b9, msgs
// fa1c4990 and 5eed8c23, SPL-7967): "until it has an assignee the reporter
// is the assignee", and "there must not be any unassigned issues".

// codeAssigneeRequired is the refusal of an update that clears the assignee.
const codeAssigneeRequired = "assignee_required"

// reporterAssignee gives an issue filed with no assignee its reporter, the
// actor that files it, when the actor can hold it (a member of the tenant or
// an agent its roster announces, the box-lock rule included). A hub-internal
// actor that is neither (the door-off rig's "wui") leaves it as it was.
func (s *Server) reporterAssignee(ctx context.Context, tenant, actor string, in *store.Issue) {
	if in.Assignee != "" || actor == "" {
		return
	}
	if s.checkAssigneeBy(ctx, tenant, actor, actor) == nil {
		in.Assignee = actor
	}
}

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
