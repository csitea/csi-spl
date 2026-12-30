package hub

import (
	"context"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
)

// The role consumer group (spec 059 §11.1 S5, with CLE-77911's fleet lease).
// A channel post fans out per member box (spec 058 H7), so a role seated on
// two machines - c-002@box-desk and c-002@sat - would handle one post twice.
// For a role agent the hub instead routes to the box of that role's current
// fleet lease holder (fleet_leases, rdb 0094): Kafka's consumer group with
// one active member. Every other member keeps its normal delivery.
//
// Who is a role agent: the reserved ids of the role (spec 058 §3.0: 001 the
// orchestrator, 002 / 003 the master and failover dispatchers), in either id
// grammar, on every box. Only the orch and dispatch rows are read: any other
// row in fleet_leases (a `spawn` / `deploy` mutex of spec 068 L5, a
// watchdog) is no seat and never re-routes a channel (spec 101 D1).
//
// Handover (the lease moves by CAS on gen, spec 058 §3.5; a spec 060 rotation
// keeps <ID>@<box>, so it moves nothing here):
//   - the route is decided when the post commits, from the lease read then;
//     the next post after a move goes to the new holder;
//   - a row already queued stays with its box (at-least-once). Its recv frame
//     re-reads the lease, so a non-holder's role agent is left out of it -
//     unless that leaves the frame empty, when the row's box gets it anyway:
//     the post was routed there, and dropping it would lose it. The old
//     holder's agent is told STANDBY and does not act; the new one is told
//     ACTIVE and sweeps what the old one left unanswered
//     (do_spl_unanswered_sweep);
//   - a stalled holder: a lease not renewed for RoleLeaseStale (the loops'
//     LEASE_STALE, 180 s) is ignored and the post fans out to every member
//     box as before, so a dead holder never swallows a post. So does a lease
//     whose holder box seats none of the role's agents in that channel, or is
//     not in the channel's box pins (spec 164 5.1), and a lease the store
//     cannot read.

// roleNumbers is the reserved agent numbers of each fleet lease role.
var roleNumbers = map[string][]string{"orch": {"001"}, "dispatch": {"002", "003"}}

// DefaultRoleLeaseStale is RoleLeaseStale's zero value: LEASE_STALE's default.
const DefaultRoleLeaseStale = 180 * time.Second

// roleSeats maps a role agent number to the box(es) holding its role. A
// number not in it is no role agent; nil routes like before S5.
type roleSeats map[string]map[string]bool

// roleSeats reads the tenant's live fleet leases.
func (s *Server) roleSeats(ctx context.Context, tenant string) roleSeats {
	leases, err := s.o.Store.FleetLeases(ctx, tenant, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("fleet leases: channel posts fan out to every member box")
		return nil
	}
	stale := s.o.RoleLeaseStale
	if stale <= 0 {
		stale = DefaultRoleLeaseStale
	}
	var out roleSeats
	for _, l := range leases {
		id, box := agentid.SplitAtBox(l.Holder)
		nums := roleNumbers[l.Role]
		if nums == nil || l.Gen == 0 || l.Age > stale || box == "" || !agentid.IsAgent(id) {
			continue
		}
		for _, n := range nums {
			if out == nil {
				out = roleSeats{}
			}
			if out[n] == nil {
				out[n] = map[string]bool{}
			}
			out[n][box] = true
		}
	}
	return out
}

// seated keeps the roles whose holder box seats one of the role's agents in
// this channel (members: box -> agents); the others fan out as before.
func (r roleSeats) seated(members map[string][]string) roleSeats {
	var out roleSeats
	for n, boxes := range r {
		for box := range boxes {
			if hostsNumber(members[box], n) {
				if out == nil {
					out = roleSeats{}
				}
				out[n] = boxes
				break
			}
		}
	}
	return out
}

// filter is agents on box minus the role agents whose role is held elsewhere.
func (r roleSeats) filter(box string, agents []string) []string {
	if len(r) == 0 {
		return agents
	}
	var out []string
	for _, a := range agents {
		if boxes, ok := r[roleNumber(a)]; !ok || boxes[box] {
			out = append(out, a)
		}
	}
	return out
}

// narrow keeps the boxes that hold id's role, so a bare role id a browser
// tags (@c-001, seated on every box) goes to the lease holder (owner
// 2026-10-05, t1 dc6d5e3f) instead of ambiguous_to_box. No live lease for
// that role, or none of boxes holds it: boxes unchanged. In a channel pinned
// to pins only the listed boxes count (SPL-9880), so a holder off the list
// leaves the listed ones; with none listed the lease alone decides, and the
// caller refuses that box with channel_box_mismatch.
func (r roleSeats) narrow(id string, boxes, pins []string) []string {
	held := r[roleNumber(id)]
	if held == nil {
		return boxes
	}
	off := func(b string) bool { return !pinsAllow(pins, b) }
	if listed := slices.DeleteFunc(slices.Clone(boxes), off); len(listed) > 0 {
		boxes = listed
	}
	var out []string
	for _, b := range boxes {
		if held[b] {
			out = append(out, b)
		}
	}
	if len(out) == 0 {
		return boxes
	}
	return out
}

// roleTagBoxes is narrow for a bare tag m.To in channel ("" = the channel of
// m's topic). Unreadable pins narrow by the lease alone: dispatchCheckIn's
// own pin check runs next and refuses (fail closed).
func (s *Server) roleTagBoxes(ctx context.Context, tenant, channel string, m *msg.Message, boxes []string, parent ...string) []string {
	seats := s.roleSeats(ctx, tenant)
	if seats[roleNumber(m.To)] == nil {
		return boxes
	}
	if channel == "" {
		channel, _ = s.o.Store.TopicChannel(ctx, tenant, m.TaskID) //nolint:errcheck // read again, and refused, by dispatchCheckIn
	}
	pins, _ := s.boxPinsFor(ctx, tenant, channel, append([]string{m.TaskID}, parent...)...) //nolint:errcheck // as above
	return seats.narrow(m.To, boxes, pins)
}

// roleNumber is an agent id's number ("" for a non-agent participant).
func roleNumber(id string) string {
	if !agentid.IsAgent(id) {
		return ""
	}
	return agentid.Number(id)
}

func hostsNumber(agents []string, n string) bool {
	for _, a := range agents {
		if roleNumber(a) == n {
			return true
		}
	}
	return false
}
