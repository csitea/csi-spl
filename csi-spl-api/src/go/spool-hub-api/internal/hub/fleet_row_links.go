package hub

import (
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// No queue row without its discussion and its issue (spec 153 3.44, SPL-9351;
// owner HUM-10, t1 3830d600). The store refuses it (store.ErrAskUnlinked);
// this file says what is missing.

// askUnlinkedToken is the refusal of a queue row without its links: final, a
// retry of the same call changes nothing.
const askUnlinkedToken = "ask_unlinked"

// askUnlinked names the link a refused queue row lacks.
func askUnlinked(a store.FleetAsk, issueKey string) *issueErr {
	why := "an issue (issue_key)"
	if a.Discussion == "" {
		why = "a discussion (put the ask again with one)"
		if a.IssueKey == "" && issueKey == "" {
			why += " and an issue (issue_key)"
		}
	}
	return &issueErr{http.StatusConflict, askUnlinkedToken, "a queue row needs " + why}
}
