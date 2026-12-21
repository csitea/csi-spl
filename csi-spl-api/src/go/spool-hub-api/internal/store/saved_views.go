package store

import (
	"context"
	"errors"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
)

// Saved views: a person's (or a box's) saved searches, the Favorites of the
// Views section (spec 209 sections 4.1-4.7, build row A2, SPL-8761; table
// rdb 0407, row R2). A view is a named search line with its sort and kind
// filter; no hit is stored. Every read and write is the caller's own: the
// owner is a person's HUM-n or an agent token's "box:<box>", resolved by
// the hub, never a request field. The Postgres driver runs each statement
// under the tenant AND the owner (rdb 0407's RESTRICTIVE owner_scope), so
// another owner's view is ErrNotFound, never readable.

// ViewsCap is the most stored views one owner keeps in one workspace
// (spec 209 Q6 = A).
const ViewsCap = 100

// ViewNameMax is a view name's limit in characters, after trim.
const ViewNameMax = 80

// The saved-view refusals (spec 209 4.6), each mapped by the hub.
var (
	ErrViewNameTaken = errors.New("store: view name taken")
	ErrViewsCap      = errors.New("store: views cap reached")
	ErrBadViewOrder  = errors.New("store: order is not exactly the owner's views")
)

// SavedView is one stored view. Types "" is NULL: the query's own type: or
// the default kinds.
type SavedView struct {
	ViewID    string
	Name      string
	Q         string
	Sort      string // newest | relevance
	Types     string
	Position  int
	CreatedAt time.Time
	UpdatedAt time.Time
}

// SavedViewStore is the saved-views half of the store contract. A driver
// that does not implement it keeps no views (the hub answers 501). owner is
// the resolved caller; every method sees that owner's views only.
type SavedViewStore interface {
	// ListViews is owner's views in workspace tenant, by position.
	ListViews(ctx context.Context, tenant, owner string) ([]SavedView, error)
	// CreateView stores v (its ViewID minted by the caller) at the end of
	// the list. ErrViewsCap at ViewsCap views, ErrViewNameTaken when the
	// folded name is one of owner's.
	CreateView(ctx context.Context, tenant, owner string, v SavedView, now time.Time) (SavedView, error)
	// UpdateView applies edit to owner's view id and stores the result:
	// ErrNotFound when owner has no such view, ErrViewNameTaken as Create,
	// edit's own error as is (nothing stored). edit runs under the owner's
	// lock, so it sees the stored view, not a stale read.
	UpdateView(ctx context.Context, tenant, owner, id string, now time.Time, edit func(*SavedView) error) (SavedView, error)
	// ReorderViews sets the order to ids, which must be every view of owner
	// exactly once (ErrBadViewOrder), and answers the new list.
	ReorderViews(ctx context.Context, tenant, owner string, ids []string, now time.Time) ([]SavedView, error)
	// DeleteView removes owner's view id; ErrNotFound when none.
	DeleteView(ctx context.Context, tenant, owner, id string) error
}

// ViewNameKey is a name's uniqueness key: trimmed, folded (lower case,
// accents off, search.Fold), at most ViewNameMax characters (rdb 0407's
// name_key CHECK). "Q4 plan" and " q4 PLAN" are one name.
func ViewNameKey(name string) string {
	k := search.Fold(strings.TrimSpace(name))
	if utf8.RuneCountInString(k) > ViewNameMax {
		k = string([]rune(k)[:ViewNameMax])
	}
	return k
}

// viewWakeKey is the WUI wake key of a person's views write ("v:<human>",
// spec 209 4.7); a box holds no browser socket, so its writes announce
// nothing ("").
func viewWakeKey(owner string) string {
	if strings.HasPrefix(owner, "HUM-") {
		return "v:" + owner
	}
	return ""
}

// checkViewOwner is the store half of the owner's fail-closed: an empty
// owner would match no row under rdb 0407, but is refused before Postgres.
func checkViewOwner(tenant, owner string) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	if strings.TrimSpace(owner) == "" || len(owner) > 70 {
		return ErrNoPerson
	}
	return nil
}

// sortViews orders a list by position, then by creation.
func sortViews(vs []SavedView) {
	sort.SliceStable(vs, func(i, j int) bool {
		if vs[i].Position != vs[j].Position {
			return vs[i].Position < vs[j].Position
		}
		return vs[i].CreatedAt.Before(vs[j].CreatedAt)
	})
}

// sameIDSet reports whether ids holds every id of have exactly once.
func sameIDSet(have, ids []string) bool {
	if len(ids) != len(have) {
		return false
	}
	seen := make(map[string]bool, len(ids))
	for _, id := range ids {
		if seen[id] {
			return false
		}
		seen[id] = true
	}
	for _, id := range have {
		if !seen[id] {
			return false
		}
	}
	return true
}

// The Memory driver keeps its views beside the store rather than in it
// (memory.go is shared by every lane), keyed (tenant, owner) -> views, under
// one lock: the Postgres advisory lock's twin (spec 209 4.6, concurrency).
var (
	memViewsMu sync.Mutex
	memViews   = map[*Memory]map[[2]string][]SavedView{}
)

func (s *Memory) viewsOf(tenant, owner string) []SavedView {
	return memViews[s][[2]string{tenant, owner}]
}

func (s *Memory) putViews(tenant, owner string, vs []SavedView) {
	if memViews[s] == nil {
		memViews[s] = map[[2]string][]SavedView{}
	}
	memViews[s][[2]string{tenant, owner}] = vs
}

// wakeViews announces a person's views write, as the Postgres pg_notify.
func (s *Memory) wakeViews(tenant, owner string) {
	if k := viewWakeKey(owner); k != "" {
		s.wake.notifyWUI(tenant, k)
	}
}

// ListViews is SavedViewStore.ListViews.
func (s *Memory) ListViews(_ context.Context, tenant, owner string) ([]SavedView, error) {
	if err := checkViewOwner(tenant, owner); err != nil {
		return nil, err
	}
	memViewsMu.Lock()
	defer memViewsMu.Unlock()
	out := slices.Clone(s.viewsOf(tenant, owner))
	sortViews(out)
	return out, nil
}

// nameTaken: key is the name key of one of vs other than id.
func nameTaken(vs []SavedView, key, id string) bool {
	return slices.ContainsFunc(vs, func(v SavedView) bool { return v.ViewID != id && ViewNameKey(v.Name) == key })
}

func viewIDs(vs []SavedView) []string {
	out := make([]string, len(vs))
	for i, v := range vs {
		out[i] = v.ViewID
	}
	return out
}

// CreateView is SavedViewStore.CreateView.
func (s *Memory) CreateView(_ context.Context, tenant, owner string, v SavedView, now time.Time) (SavedView, error) {
	if err := checkViewOwner(tenant, owner); err != nil {
		return SavedView{}, err
	}
	memViewsMu.Lock()
	defer memViewsMu.Unlock()
	vs := s.viewsOf(tenant, owner)
	if len(vs) >= ViewsCap {
		return SavedView{}, ErrViewsCap
	}
	if nameTaken(vs, ViewNameKey(v.Name), "") {
		return SavedView{}, ErrViewNameTaken
	}
	v.Position = 0
	for _, o := range vs {
		v.Position = max(v.Position, o.Position+1)
	}
	v.CreatedAt, v.UpdatedAt = now, now
	s.putViews(tenant, owner, append(slices.Clone(vs), v))
	s.wakeViews(tenant, owner)
	return v, nil
}

// UpdateView is SavedViewStore.UpdateView.
func (s *Memory) UpdateView(_ context.Context, tenant, owner, id string, now time.Time, edit func(*SavedView) error) (SavedView, error) {
	if err := checkViewOwner(tenant, owner); err != nil {
		return SavedView{}, err
	}
	memViewsMu.Lock()
	defer memViewsMu.Unlock()
	vs := slices.Clone(s.viewsOf(tenant, owner))
	i := slices.IndexFunc(vs, func(v SavedView) bool { return v.ViewID == id })
	if i < 0 {
		return SavedView{}, ErrNotFound
	}
	v := vs[i]
	if err := edit(&v); err != nil {
		return SavedView{}, err
	}
	if nameTaken(vs, ViewNameKey(v.Name), id) {
		return SavedView{}, ErrViewNameTaken
	}
	v.ViewID, v.Position, v.CreatedAt, v.UpdatedAt = id, vs[i].Position, vs[i].CreatedAt, now
	vs[i] = v
	s.putViews(tenant, owner, vs)
	s.wakeViews(tenant, owner)
	return v, nil
}

// ReorderViews is SavedViewStore.ReorderViews.
func (s *Memory) ReorderViews(_ context.Context, tenant, owner string, ids []string, now time.Time) ([]SavedView, error) {
	if err := checkViewOwner(tenant, owner); err != nil {
		return nil, err
	}
	memViewsMu.Lock()
	defer memViewsMu.Unlock()
	vs := slices.Clone(s.viewsOf(tenant, owner))
	if !sameIDSet(viewIDs(vs), ids) {
		return nil, ErrBadViewOrder
	}
	pos := make(map[string]int, len(ids))
	for i, id := range ids {
		pos[id] = i
	}
	for i := range vs {
		if p := pos[vs[i].ViewID]; p != vs[i].Position {
			vs[i].Position, vs[i].UpdatedAt = p, now
		}
	}
	sortViews(vs)
	s.putViews(tenant, owner, vs)
	s.wakeViews(tenant, owner)
	return slices.Clone(vs), nil
}

// DeleteView is SavedViewStore.DeleteView.
func (s *Memory) DeleteView(_ context.Context, tenant, owner, id string) error {
	if err := checkViewOwner(tenant, owner); err != nil {
		return err
	}
	memViewsMu.Lock()
	defer memViewsMu.Unlock()
	vs := s.viewsOf(tenant, owner)
	i := slices.IndexFunc(vs, func(v SavedView) bool { return v.ViewID == id })
	if i < 0 {
		return ErrNotFound
	}
	s.putViews(tenant, owner, slices.Delete(slices.Clone(vs), i, i+1))
	s.wakeViews(tenant, owner)
	return nil
}

// dropMemberViews removes a removed member's views (spec 209 4.6, the
// Memory twin of removeMemberTx's last statement). It announces nothing:
// the human has no session left in that workspace.
func (s *Memory) dropMemberViews(tenant, humanID string) {
	memViewsMu.Lock()
	defer memViewsMu.Unlock()
	if byOwner := memViews[s]; byOwner != nil {
		delete(byOwner, [2]string{tenant, humanID})
	}
}
