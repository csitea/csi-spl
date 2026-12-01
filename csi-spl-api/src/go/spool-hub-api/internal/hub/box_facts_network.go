package hub

import "context"

// A box's network facts (IP addresses, gateway, DNS servers) on the roster
// view follow the directory rule of spec 071 row T13 (owner, t1 78f0138c,
// form 5ef46a79: "N - No, hide them like the directory paths"): a reader
// the T13 gate does not show the box reads boxes[].network_redacted in
// place of boxes[].network, and the addresses are never sent. The decision
// is T13's boxDetailGate, unchanged: the operator workspace's admin sees
// every box; a workspace admin elsewhere sees a box no other workspace has
// and a box whose box-owner lock names them; everyone else sees none.

// networkGate is one roster read's gate on network facts. It reads the
// gate on first use only, so a roster with no network facts pays no read.
type networkGate struct {
	s      *Server
	ctx    context.Context
	tenant string
	hum    string // "" = no member session (token door, or the door-off guest)
	g      *boxDetailGate
}

// shows reports whether the reader may see box's network facts.
func (n *networkGate) shows(box string) bool {
	if n.g == nil {
		g := n.read()
		n.g = &g
	}
	return n.g.shows(box)
}

// read is the reader's T13 gate. The door-off guest (lde) reads every view,
// as allowed() lets it; a token read or a failed access read sees none.
func (n *networkGate) read() boxDetailGate {
	if n.hum == "" {
		return boxDetailGate{all: n.s.o.ViewDoor == ViewDoorOff}
	}
	a, err := n.s.access(n.ctx, n.hum, n.tenant)
	if err != nil {
		return boxDetailGate{}
	}
	return n.s.boxDetailGateFor(n.ctx, n.tenant, a)
}

// setFacts puts f on v: os, run-times, system and their time always; the
// network only when gate shows the box, else network_redacted.
func (v *viewBox) setFacts(f boxFacts, gate *networkGate) {
	v.OS, v.Runtimes, v.System = f.os, f.runtimes, f.system
	if f.network != nil {
		if gate.shows(v.BoxID) {
			v.Network = f.network
		} else {
			v.NetworkRedacted = true
		}
	}
	if !f.reportedAt.IsZero() {
		at := rfc(f.reportedAt)
		v.FactsReportedAt = &at
	}
}
