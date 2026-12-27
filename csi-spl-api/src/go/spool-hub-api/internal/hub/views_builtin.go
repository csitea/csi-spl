package hub

import (
	"net/http"
	"strings"
)

// The built-in first view of every person's Favorites, "Unanswered polls"
// (spec 209 4.9, Q8 = B, build row A5, SPL-8763). It is not a saved_views
// row: the hub adds it on the wire only, so it takes no place under
// store.ViewsCap and is never renamed, moved or deleted.

// builtinViewID is its view_id, the same for every person in every workspace
// (stored ids are minted by internal/uid).
const builtinViewID = "00000000-0000-4000-8000-000000000001"

// wireBuiltin is the built-in view on the wire. Nobody ever edits it, so its
// updated_at is the epoch.
func wireBuiltin() map[string]any {
	return map[string]any{"view_id": builtinViewID, "name": "Unanswered polls", "q": "has:poll is:unanswered", "sort": "newest",
		"types": nil, "position": 0, "builtin": true, "updated_at": "1970-01-01T00:00:00Z"}
}

// hasBuiltin: a person has the built-in view, a box or a demo visitor not.
func (q viewsReq) hasBuiltin() bool { return !q.demo && strings.HasPrefix(q.owner, "HUM-") }

// refuseBuiltin answers 409 built_in_view when id is the built-in view's.
func refuseBuiltin(w http.ResponseWriter, id string) bool {
	if id != builtinViewID {
		return false
	}
	writeErr(w, http.StatusConflict, "built_in_view", "the built-in Unanswered polls view cannot be renamed, edited or deleted")
	return true
}
