package hub

import (
	"net/http"
	"sort"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Entry for a member (spec 107 FR-23, row T035a, the office cut):
//
//	PUT /v1/hours/crew-entries {member, entries: [{day, target, minutes, note?}]}
//
// A workspace-wide hours.approve holder enters or fixes days of another
// member of this workspace. Every row lands proposed with entered_by = the
// caller, so the member's week shows it to approve (FR-17 step 2); a fix of
// a row the member had approved returns it to proposed. A frozen or approved
// period is refused (409 period_frozen): Return (PUT /v1/hours/periods) stays
// the only way back. The crew scope (a foreman for their crew, T033) and
// Dispute stay with T035; this file is where they go.

type hoursCrewEntry struct {
	Day     string `json:"day"`
	Target  string `json:"target"`
	Minutes int    `json:"minutes"`
	Note    string `json:"note"`
}

type hoursCrewBody struct {
	Member  string           `json:"member"`
	Entries []hoursCrewEntry `json:"entries"`
}

// hoursCrewRowJSON is one written row as the store holds it.
type hoursCrewRowJSON struct {
	Day       string `json:"day"`
	Target    string `json:"target"`
	Kind      string `json:"kind"`
	Minutes   int    `json:"minutes"`
	State     string `json:"state"`
	Note      string `json:"note,omitempty"`
	EnteredBy string `json:"entered_by"`
}

// hoursCrewMember is the member of this workspace the body names; false once
// it has answered: 403 for the caller's own days, 404 for no such member.
func (s *Server) hoursCrewMember(w http.ResponseWriter, r *http.Request, c hoursTeamCaller, member string) (hoursMe, bool) {
	if member == c.hum {
		writeErr(w, http.StatusForbidden, "self_entry", "enter your own hours on PUT /v1/me/hours")
		return hoursMe{}, false
	}
	h, ok := s.o.Store.(store.Humans)
	if !ok || !humanIDRe.MatchString(member) {
		writeErr(w, http.StatusNotFound, "not_found", "no such member")
		return hoursMe{}, false
	}
	if _, err := s.memberRoleAny(r.Context(), h, c.tenant.ID, member); err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "no such member")
		return hoursMe{}, false
	}
	return hoursMe{tenant: c.tenant, hum: member, st: c.st, set: c.set}, true
}

// PUT /v1/hours/crew-entries: all or none; answers the rows written.
func (s *Server) handlePutHoursCrewEntries(w http.ResponseWriter, r *http.Request) {
	c, ok := s.hoursTeamAuth(w, r, rbac.HoursApprove)
	if !ok {
		return
	}
	var body hoursCrewBody
	if !decodeHoursBody(w, r, &body, "body must be {member, entries: [{day, target, minutes, note?}]}") {
		return
	}
	if len(body.Entries) == 0 || len(body.Entries) > store.MaxHoursEntriesBatch {
		writeErr(w, http.StatusBadRequest, "bad_hours", "entries must hold 1..400 rows")
		return
	}
	m, ok := s.hoursCrewMember(w, r, c, body.Member)
	if !ok {
		return
	}
	ctx, now := r.Context(), s.o.Now()
	loc, err := s.hoursZone(ctx, m, now)
	if err != nil {
		s.hoursFail(w, c.tenant.ID, "crew zone", err)
		return
	}
	b := &hoursBatch{s: s, c: m, loc: loc, now: now, periods: map[string]*hoursPeriod{}}
	in := make([]hoursEntryBody, 0, len(body.Entries))
	for _, e := range body.Entries {
		in = append(in, hoursEntryBody{Day: e.Day, Target: e.Target, Minutes: e.Minutes,
			State: store.HoursProposed, Note: e.Note})
	}
	es, bad, err := b.entries(ctx, in)
	for i := range es {
		es[i].EnteredBy = c.hum
	}
	if bad == "" && err == nil {
		err = c.st.PutHoursEntries(ctx, c.tenant.ID, m.hum, es, c.hum, now)
	}
	if bad != "" || err != nil {
		s.hoursRefuse(w, c.tenant.ID, bad, err)
		return
	}
	s.o.Log.Info().Str("tenant", c.tenant.ID).Str("by", c.hum).Str("member", m.hum).Int("rows", len(es)).
		Msg("hours.crew_entries")
	s.writeHoursCrewRows(w, r, c, m.hum, es)
}

// writeHoursCrewRows answers the work rows of es as they read after the write.
func (s *Server) writeHoursCrewRows(w http.ResponseWriter, r *http.Request, c hoursTeamCaller, member string, es []store.HoursEntry) {
	want := map[[2]string]bool{}
	first, last := es[0].Day, es[0].Day
	for _, e := range es {
		want[[2]string{e.Day, e.Target}] = true
		first, last = min(first, e.Day), max(last, e.Day)
	}
	stored, err := c.st.HoursEntries(r.Context(), c.tenant.ID, member, first, last)
	if err != nil {
		s.hoursFail(w, c.tenant.ID, "crew read back", err)
		return
	}
	rows := []hoursCrewRowJSON{}
	for _, e := range stored {
		if e.Kind == store.HoursKindWork && want[[2]string{e.Day, e.Target}] {
			rows = append(rows, hoursCrewRowJSON{Day: e.Day, Target: e.Target, Kind: e.Kind, Minutes: e.Minutes,
				State: e.State, Note: e.Note, EnteredBy: e.EnteredBy})
		}
	}
	sort.SliceStable(rows, func(i, j int) bool { return rows[i].Day < rows[j].Day })
	writeJSON(w, http.StatusOK, map[string]any{"member_id": member, "entries": rows})
}

func (s *Server) routeHoursForeman(mux *http.ServeMux) {
	mux.HandleFunc("PUT /v1/hours/crew-entries", s.handlePutHoursCrewEntries)
	mux.HandleFunc("OPTIONS /v1/hours/crew-entries", s.hoursPreflight)
}
