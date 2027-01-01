package hub

import (
	"context"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// listRules makes a list of topics follow the topic page for one reader:
// the box owner lock (spec 025 box-owner-lock.md row B5) asked as topicDoor
// asks it, and the demo moderation (modView); the lobby row as the spec
// says. One store read a page, none when no lock applies to the reader.
// Shared by the agent's list, the bulk selection and (SPL-10291 part 4)
// the member's list.
type listRules struct {
	lv    lockView
	mod   modView
	lobby string
	boxes map[string]store.TopicBoxes
}

// readListRules reads what lv hides of rows' topics. A store without
// TopicBoxesReader is asked TopicAccess per topic, whose every line then
// counts as the first (fail closed). An error means the caller answers it
// and no row.
func (s *Server) readListRules(ctx context.Context, tenant string, lv lockView, mod modView, rows []store.TopicRow) (listRules, error) {
	lr := listRules{lv: lv, mod: mod, lobby: s.o.LobbyTaskID}
	if !lv.any() || len(rows) == 0 {
		return lr, nil
	}
	firsts := make(map[string]time.Time, len(rows))
	for _, r := range rows {
		firsts[r.TaskID] = r.FirstAt
	}
	var err error
	if r, ok := s.o.Store.(store.TopicBoxesReader); ok {
		lr.boxes, err = r.TopicsBoxes(ctx, tenant, firsts, s.o.Now())
		return lr, err
	}
	lr.boxes = make(map[string]store.TopicBoxes, len(firsts))
	for task := range firsts {
		a, err := s.o.Store.TopicAccess(ctx, tenant, task, s.o.Now())
		if err != nil {
			return lr, err
		}
		lr.boxes[task] = store.TopicBoxes{All: a.Boxes, First: a.Boxes}
	}
	return lr, nil
}

// row is what the rules leave of task's row titled title: keep false = not
// listed; blank = listed with an empty title that no pattern matches.
func (lr listRules) row(task, title string) (shown string, blank, keep bool) {
	if lr.mod.dropsTopic(task, title) {
		return "", false, false
	}
	b := lr.boxes[task]
	if lr.lobby == "" || task != lr.lobby {
		return title, false, !lr.lv.hidesAny(b.All)
	}
	if lr.lv.hidesAny(b.First) {
		return "", true, true
	}
	return title, false, true
}

// agentLockView is lockViewFor for an agent on box: a lock admits its own
// box and its peers, as for the pins (lockKeepPins).
func (s *Server) agentLockView(ctx context.Context, tenant, box string) (lockView, error) {
	all, err := s.tenantLocks(ctx, tenant)
	if err != nil {
		return lockView{}, err
	}
	v := lockView{locks: map[string]*store.BoxLock{}}
	for b, l := range all {
		if !lockAdmitsBox(l, box) {
			v.locks[b] = l
		}
	}
	return v, nil
}
