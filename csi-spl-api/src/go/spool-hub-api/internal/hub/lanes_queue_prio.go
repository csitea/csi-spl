package hub

import (
	"context"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A queued row's prio is a control on the operator's Lanes tab (spec 153
// 3.31, SPL-6817; owner HUM-10, t1 e3ea5f2a, msg 0e6807c8: "I should be able
// to change the posstions by changing the prio"). The control sets the
// row's discussion's priority through the call that exists,
// PUT /v1/topics/{discussion}/priority (topic_priority.go), so nobody gets a
// new permission: prio_set says only that this reader passes that PUT's
// gates today; the PUT still decides. A row that stays read only says why.
const (
	// the ask names no discussion: no topic priority orders it
	queuedPrioLockNoDiscussion = "no_discussion"
	// its discussion is not a topic of the page's workspace the reader opens:
	// a set on this host would not reach the row the queue ranks by
	queuedPrioLockElsewhere = "other_workspace"
	// the workspace's "Who can archive topics" or the reader's role refuses
	queuedPrioLockNotAllowed = "not_allowed"
	// the queue is the operator workspace's: only its Lanes route sets it
	queuedPrioLockOperator = "operator_queue"
	// spec 153 3.34: a live role seat's prio is always 1 (lanePrio)
	livePrioLockRoleSeat = "role_seat"
	// prio_via of a row whose control writes the ask's own priority
	// (queuedPrioViaAsk), not its discussion's
	queuedPrioViaAskDoor = "ask"
)

// queuedPrioSettable opens the prio of every queued row of tenant (the
// operator workspace), and every live one (spec 153 3.34, liveDiscussion),
// whose discussion is a topic the reader opens there
// (fleetLanesView left those at queuedPrioLockOperator), when the reader
// passes the PUT's gates: a member session, a workspace that may write,
// no demo visitor, notes.send, then the archive policy, whose "starter"
// form reads the topic's opening card. The service account sets nothing.
func (s *Server) queuedPrioSettable(r *http.Request, tenant, reader string, ls []fleetLaneViewJSON) error {
	ctx := r.Context()
	s.queuedPrioViaAsk(ctx, tenant, reader, ls)
	idx := []int{}
	for i, v := range ls {
		if v.PrioLock == queuedPrioLockOperator { // queued (3.31) or live (3.34)
			idx = append(idx, i)
		}
	}
	if len(idx) == 0 {
		return nil
	}
	may, policy, from, err := s.queuedPrioCaller(r, tenant, reader)
	if err != nil {
		return err
	}
	cards := map[string]bool{} // discussion -> the reader may change it (starter policy)
	for _, i := range idx {
		ok := may
		if ok && policy == store.ArchivePolicyStarter {
			d := ls[i].Discussion
			if _, seen := cards[d]; !seen {
				card, found, cerr := s.openingCard(ctx, tenant, d)
				if cerr != nil {
					return cerr
				}
				cards[d] = found && s.mayChangeTopic(ctx, tenant, reader, from, card.FromID)
			}
			ok = cards[d]
		} else if ok {
			ok = s.mayArchiveByPolicy(ctx, tenant, reader, policy, false)
		}
		ls[i].PrioSet, ls[i].PrioLock = ok, ""
		if !ok {
			ls[i].PrioLock = queuedPrioLockNotAllowed
		}
	}
	return nil
}

// queuedPrioCaller is the reader's side of the PUT's gates (topicCaller):
// whether a member session of tenant may write a topic's priority at all,
// the workspace's archive policy and the reader's v:1 id.
func (s *Server) queuedPrioCaller(r *http.Request, tenant, reader string) (bool, string, string, error) {
	if reader == "" {
		return false, "", "", nil
	}
	ctx := r.Context()
	t, err := s.o.Store.GetTenant(ctx, tenant)
	if err != nil {
		return false, "", "", err
	}
	from, ok := s.editorID(r, tenant)
	may := ok && billing.AllowsWrite(t.BillingStatus) && !s.isDemoVisitor(ctx, tenant, reader) &&
		s.allowed(ctx, reader, tenant, rbac.NotesSend)
	return may, s.archivePolicy(t), from, nil
}

// queuedPrioViaAsk opens the queued rows locked queuedPrioLockElsewhere to
// an admin of the operator workspace (SPL-8677; owner HUM-10, t1 5f8f3c32,
// msg 801c58c3: "the ui does not let me to change the prio ( which IS a
// bug"). A set of their discussion's priority on this host would not reach
// the workspace that holds the topic, so the control writes the ASK's own
// priority through PUT /v1/operator/fleet-asks/{ask_id}/priority
// (fleet_ask_order.go), whose gate (operatorActor: an admin of the operator
// workspace, never an act-as clone, which this route never serves) this
// mirrors; the PUT still decides. Every other reader, the service account
// included, keeps the lock and its title. A live row keeps its lock.
func (s *Server) queuedPrioViaAsk(ctx context.Context, tenant, reader string, ls []fleetLaneViewJSON) {
	idx := []int{}
	for i, v := range ls {
		if v.State == laneStateQueued && v.AskID != "" && v.PrioLock == queuedPrioLockElsewhere {
			idx = append(idx, i)
		}
	}
	if _, order := s.o.Store.(store.FleetAskOrder); len(idx) == 0 || reader == "" || !order {
		return
	}
	if a, err := s.access(ctx, reader, tenant); err != nil || a.Role != rbac.Admin {
		return // not an admin here: the lock stays
	}
	for _, i := range idx {
		ls[i].PrioSet, ls[i].PrioLock, ls[i].PrioVia = true, "", queuedPrioViaAskDoor
	}
}
