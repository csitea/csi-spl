package hub

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode/utf8"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Read-only viewer API for the WUI (specs/003 contracts/view-v1.md, US7).
// GET only; a read never delivers, drains, claims or touches roster/pins
// (FR-019). The browser never uses /v1/ws.

// View door modes (Options.ViewDoor).
const (
	ViewDoorToken = "token" // default: a view token is required (OQ-16)
	ViewDoorOff   = "off"   // lde only (config refuses it elsewhere): no door
	// ViewDoorSession: member sessions only, credentialed CORS (010 FR-009).
	ViewDoorSession = "session"
)

const (
	viewLimitDefault = 50
	viewLimitMax     = 200
	subjectMax       = 140
)

var uuidRe = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

func (s *Server) routeView(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/view/roster", s.viewHandler(s.handleViewRoster))
	// R2-5: the stamped views answer an unchanged repeat read from the
	// tenant's change stamp (view_stamp.go, rdb 0103).
	mux.HandleFunc("GET /v1/view/channels", s.viewDoor(s.handleViewChannels, stampNoDeliveries)) // P5-10
	mux.HandleFunc("GET /v1/view/topics", s.stampedView(s.handleViewTopics))
	mux.HandleFunc("GET /v1/view/topics/{task_id}", s.stampedView(s.handleViewTopic))
	mux.HandleFunc("GET /v1/view/topics/{task_id}/children", s.stampedView(s.handleViewChildren))
	mux.HandleFunc("GET /v1/view/locate/{id}", s.handleViewLocate)      // SPL-959 old links
	mux.HandleFunc("GET /v1/view/host/{tenant}", s.handleViewHost)      // SPL-9407 is my workspace's host up
	mux.HandleFunc("POST /v1/view/ids", s.viewHandler(s.handleViewIDs)) // HUM-10 id links
	mux.HandleFunc("OPTIONS /v1/view/ids", s.viewIDsPreflight)
	mux.HandleFunc("POST /v1/view/previews", s.viewHandler(s.handleViewPreviews)) // topic e1f8f797 link previews
	mux.HandleFunc("OPTIONS /v1/view/previews", s.viewIDsPreflight)
	mux.HandleFunc("GET /v1/view/archived", s.stampedView(s.handleViewArchived)) // specs/041
	mux.HandleFunc("GET /v1/view/messages/{msg_id}/topic", s.handleViewTopicSize)
	mux.HandleFunc("GET /v1/view/messages/{msg_id}/move", s.handleViewMove) // specs/045
	s.routeSearch(mux)                                                      // search-v1.md
	s.routeTopicPriority(mux)                                               // spec 150 B3, topic_priority.go
	s.routeTopicPause(mux)                                                  // spec 179 B2, topic_pause.go
	s.routeTopicFree(mux)                                                   // spec 186 7.1.9, topic_free.go
	s.routeTopicClose(mux)                                                  // spec 186 7.1.9, topic_close.go
	s.routeTopicLoops(mux)                                                  // spec 182 L2, topic_loop.go
	s.routeMessageTagReads(mux)                                             // spec 212 M3, message_tag_reads.go
	s.routeTopicTags(mux)                                                   // spec 196 T3, topic_tags.go
	s.routeAgentAliases(mux)                                                // spec 061
	mux.HandleFunc("GET /v1/me/reads", s.handleReadMarks)                   // CLE-77930, rdb 0098
	mux.HandleFunc("PUT /v1/me/reads", s.handleReadMarks)
	mux.HandleFunc("OPTIONS /v1/me/reads", s.readMarksPreflight)
	mux.HandleFunc("GET /v1/view/flow", s.handleViewFlow) // spec 062, contracts/flow-v1.md
	mux.HandleFunc("/v1/view/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodOptions {
			s.preflight(w, r)
			return
		}
		if r.Method == http.MethodGet || r.Method == http.MethodHead {
			writeErr(w, http.StatusNotFound, "not_found", "no such view")
			return
		}
		w.Header().Set("Allow", "GET, OPTIONS")
		writeErr(w, http.StatusMethodNotAllowed, "method_not_allowed", "the viewer API is read-only")
	})
	mux.HandleFunc("OPTIONS /v1/files/{file_id}", s.filesPreflight)
}

// allowOrigin sets the CORS response headers when Origin is on the cnf
// allow-list (FR-021). Never "*"; credentials only in the session door, and
// only for an exact allow-listed origin (010 OQ-A1 (a)).
func (s *Server) allowOrigin(w http.ResponseWriter, r *http.Request) bool {
	o := r.Header.Get("Origin")
	if !s.originAllowed(o) {
		return false
	}
	h := w.Header()
	h.Set("Access-Control-Allow-Origin", o)
	h.Add("Vary", "Origin")
	if s.o.ViewDoor == ViewDoorSession {
		h.Set("Access-Control-Allow-Credentials", "true")
	}
	return true
}

// corsMaxAge is how long a browser may reuse a CORS preflight answer: the
// longest Chrome honours (2 h; Firefox allows 24 h). At 600 s nearly every
// write after ten quiet minutes paid an extra OPTIONS round trip first (prd
// 24 h to 2026-09-28: 67 OPTIONS for 63 POST /api/v1/auth/events). A browser
// re-asks on its own whenever a request needs a method or header the cached
// answer did not list, so a longer life never admits anything new.
const corsMaxAge = "7200"

func (s *Server) preflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET")
		// If-None-Match: the WUI sends the channels ETag it holds itself
		// (perf round 5 P5-10), a non-safelisted request header.
		h.Set("Access-Control-Allow-Headers", "Authorization, X-Locale, If-None-Match")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

// viewHandler resolves the tenant, applies CORS and the view door.
func (s *Server) viewHandler(next func(http.ResponseWriter, *http.Request, store.Tenant)) http.HandlerFunc {
	return s.viewDoor(next, stampOff)
}

// stampedView is viewHandler plus the change-stamp gate (view_stamp.go). Only
// for a view whose every DB read is a table rdb 0103 triggers on, and whose
// body depends on nothing else but stampKey and message expiry: the roster
// is not one (its online flag is process memory).
func (s *Server) stampedView(next func(http.ResponseWriter, *http.Request, store.Tenant)) http.HandlerFunc {
	return s.viewDoor(next, stampAll)
}

func (s *Server) viewDoor(next func(http.ResponseWriter, *http.Request, store.Tenant), stamp stampScope) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		// A view is a read: the door, the permit and the handler share one
		// membership lookup (store.WithMemo).
		r = r.WithContext(store.WithMemo(r.Context()))
		if s.allowOrigin(w, r) {
			// The WUI reads the tag to send it back (P5-10).
			w.Header().Set("Access-Control-Expose-Headers", "ETag")
		}
		// specs/026: the session's active tenant (the view token format is
		// owner question OQ-16; until it is decided the token door admits
		// nobody, fail closed).
		t, hum, ok := s.humanTenant(w, r)
		if !ok {
			return
		}
		if stamp != stampOff {
			var done bool
			if w, done = s.stampGate(w, r, t.ID, hum, stamp); done {
				return
			}
		}
		next(w, r, t)
	}
}

// sessionFor returns the HUM-* id of a member session of tenant, or "".
func (s *Server) sessionFor(r *http.Request, tenant string) (string, error) {
	if s.o.Auth == nil {
		return "", nil
	}
	sess, err := s.o.Auth.SessionForTenant(r, tenant)
	if err != nil {
		return "", err
	}
	return sess.HumanID, nil
}

// ---- cursors ------------------------------------------------------------------

func encCursor(at time.Time, id string) string {
	return base64.RawURLEncoding.EncodeToString([]byte(at.UTC().Format(time.RFC3339Nano) + "|" + id))
}

func decCursor(c string) (time.Time, string, error) {
	b, err := base64.RawURLEncoding.DecodeString(c)
	if err != nil {
		return time.Time{}, "", err
	}
	ts, id, ok := strings.Cut(string(b), "|")
	if !ok || id == "" {
		return time.Time{}, "", errors.New("cursor")
	}
	at, err := time.Parse(time.RFC3339Nano, ts)
	return at, id, err
}

func viewLimit(r *http.Request) int {
	n, err := strconv.Atoi(r.URL.Query().Get("limit"))
	switch {
	case err != nil || n <= 0:
		return viewLimitDefault
	case n > viewLimitMax:
		return viewLimitMax
	}
	return n
}

func rfc(t time.Time) string { return t.UTC().Format(time.RFC3339Nano) }

// parseTriBool applies a "true"/"false"/absent query flag to dst, writing 400
// and returning false on anything else. It replaces a per-request
// map[string]*bool literal that existed only to loop over two flags.
func parseTriBool(w http.ResponseWriter, v, name string, dst *bool) bool {
	switch v {
	case "":
	case "true":
		*dst = true
	case "false":
		*dst = false
	default:
		writeErr(w, http.StatusBadRequest, "bad_json", name+" must be true or false")
		return false
	}
	return true
}

// ---- handlers ------------------------------------------------------------------

type viewBox struct {
	BoxID       string   `json:"box_id"`
	PubKey      string   `json:"pubkey"`
	Revoked     bool     `json:"revoked"`
	LastHelloAt *string  `json:"last_hello_at"`
	Online      bool     `json:"online"`
	Agents      []string `json:"agents"`
	// SeatedAt is when each agent's current holder was seated (rdb 0107,
	// spec 061 3.6), agent id -> RFC3339; omitted when no agent has one.
	// A DM with a reused id draws "new holder since" at that time.
	SeatedAt map[string]string `json:"seated_at,omitempty"`
	// The box's fact sheet from its last hello that carried one (box_facts.go,
	// kept in rdb 0140), collected by the box at FactsReportedAt; every key is
	// omitted for a box that has never sent one ("not reported yet").
	OS       *wire.HostOS      `json:"os,omitempty"`
	Runtimes map[string]string `json:"runtimes,omitempty"`
	System   *wire.HostSystem  `json:"system,omitempty"`
	Network  *wire.HostNetwork `json:"network,omitempty"`
	// NetworkRedacted: the box reported network facts this reader may not
	// see (box_facts_network.go, the T13 directory gate); Network is omitted.
	NetworkRedacted bool    `json:"network_redacted,omitempty"`
	FactsReportedAt *string `json:"facts_reported_at,omitempty"`
	// AgentPresence is each roster agent's presence: its box's (presence.go),
	// except "not_running" for one its online box says does not run
	// (agent_run.go, t1 bc1a43e1).
	AgentPresence map[string]agentPresence `json:"agent_presence,omitempty"`
}

// agentPresence is one agent's row of viewBox.AgentPresence. State is
// "online", "not_running" (box online, agent not running) or "offline"; LastSeen is the box's last presence stamp, null =
// its box never said hello.
type agentPresence struct {
	State    string  `json:"state"`
	LastSeen *string `json:"last_seen"`
}

// rosterBody is GET /v1/view/roster (view-v1 §4.1). A typed envelope, not a
// map[string]any: json encodes a struct through a cached field encoder with no
// map allocation and no per-key interface boxing.
type rosterBody struct {
	Boxes  []viewBox   `json:"boxes"`
	Humans []viewHuman `json:"humans"`
}

func (s *Server) handleViewRoster(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	rs, err := s.readRoster(r.Context(), t.ID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "roster unavailable")
		return
	}
	// The box owner lock (path 5, row B5): a box locked to someone else is
	// not in this reader's roster. A reader with no member session (a token
	// door read) owns no lock: every locked box is left out.
	hum, ok := s.readerID(r, t.ID)
	if !ok {
		hum = ""
	}
	lv, err := s.lockViewFor(r.Context(), t.ID, hum)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "roster unavailable")
		return
	}
	if lv.any() {
		kept := make([]store.ViewBox, 0, len(rs.Boxes))
		for _, b := range rs.Boxes {
			if !lv.hides(b.BoxID) {
				kept = append(kept, b)
			}
		}
		rs.Boxes = kept
	}
	// Online presence for every box under ONE hub-mutex hold (map reads only),
	// so the mutex that also guards routing is not taken once per box and never
	// held across the base64 / time formatting below. A box whose socket is on
	// another instance reads online from its fresh stamp (presence.go).
	online := make([]bool, len(rs.Boxes))
	now := s.o.Now()
	s.mu.Lock()
	for i, b := range rs.Boxes {
		online[i] = s.boxOnlineLocked(t.ID, b, now)
	}
	s.mu.Unlock()
	s.loadHostFacts(r.Context(), t.ID)
	gate := &networkGate{s: s, ctx: r.Context(), tenant: t.ID, hum: hum}
	out := make([]viewBox, 0, len(rs.Boxes))
	for i, b := range rs.Boxes {
		v := viewBox{BoxID: b.BoxID, PubKey: base64.StdEncoding.EncodeToString(b.PubKey), Revoked: b.Revoked, Agents: b.Agents, Online: online[i]}
		if v.Agents == nil {
			v.Agents = []string{}
		}
		if !b.LastHelloAt.IsZero() {
			at := rfc(b.LastHelloAt)
			v.LastHelloAt = &at
		}
		v.setFacts(s.hosts.get(t.ID, b.BoxID), gate)
		if len(v.Agents) > 0 {
			v.AgentPresence = make(map[string]agentPresence, len(v.Agents))
			for _, id := range v.Agents {
				v.AgentPresence[id] = agentPresence{State: agentState(v.Online, b.Running, id), LastSeen: v.LastHelloAt}
			}
		}
		if len(b.SeatedAt) > 0 {
			v.SeatedAt = make(map[string]string, len(b.SeatedAt))
			for id, at := range b.SeatedAt {
				v.SeatedAt[id] = rfc(at)
			}
		}
		out = append(out, v)
	}
	humans := viewHumans(rs, now)
	if s.readOnlySeat(r.Context(), t.ID, hum) {
		namesOnly(humans, hum)
	}
	writeJSON(w, http.StatusOK, rosterBody{Boxes: out, Humans: humans})
}

// readRoster is the roster's three reads: in ONE store call when the store
// batches them (store.RosterReader, SPL-1111: one round trip, it was three),
// else one by one. A store without the 010 tables has no avatars (and so
// lists no humans); one without a member directory names no one.
func (s *Server) readRoster(ctx context.Context, tenant string) (rs store.Roster, err error) {
	if rr, ok := s.o.Store.(store.RosterReader); ok {
		return rr.ViewRoster(ctx, tenant)
	}
	if rs.Boxes, err = s.o.Store.ViewBoxes(ctx, tenant); err != nil {
		return rs, err
	}
	if h, ok := s.o.Store.(store.Humans); ok {
		if rs.Avatars, err = h.TenantAvatars(ctx, tenant); err != nil {
			return rs, err
		}
	}
	if md, ok := s.o.Store.(store.MemberDirectory); ok {
		if rs.Members, err = md.ListMembers(ctx, tenant); err != nil {
			return rs, err
		}
	}
	if hs, ok := s.o.Store.(store.HumanStatuses); ok {
		rs.Statuses, err = hs.HumanStatuses(ctx, tenant, s.o.Now())
	}
	return rs, err
}

type viewHuman struct {
	HumanID      string  `json:"human_id"`
	AvatarFileID *string `json:"avatar_file_id"`
	// DisplayName is the name the human chose (humans.display_name, set in
	// Settings > Profile); null = none, and the WUI shows the member id.
	DisplayName *string `json:"display_name"`
	// Owner marks a business owner (role biz_owner): the member the WUI
	// always offers in the #feedback @ picker, online or not (owner,
	// 2026-09-25). Omitted for everyone else; the roster never exposes any
	// other role (TestViewRosterHumanOwnerFlag), so the People card shows only
	// this coarse owner/member distinction, not the RBAC role.
	Owner bool `json:"owner,omitempty"`
	// Interests is the member's free-text interests (humans.interests, rdb
	// 0086); omitted when none. Every tenant member reads it (People card).
	Interests *string `json:"interests,omitempty"`
	// LastSeen is when the member last switched into this tenant
	// (tenant_memberships.last_active_at); omitted when never. Like the online
	// flag it is presence, not a role, so it is not covered by the role guard.
	LastSeen *string `json:"last_seen,omitempty"`
	// Status is the member's manual status (spec 096, rdb 0141): {state,
	// note, until}; omitted when available or expired. Like last_seen it is
	// presence, not a role, so it is not covered by the role guard.
	Status *viewStatus `json:"status,omitempty"`
}

// namesOnly leaves every member but self its id, name, picture and presence
// status (025 §14: a visitor's member list is names; presence is the live
// socket's too).
func namesOnly(humans []viewHuman, self string) {
	for i := range humans {
		if h := &humans[i]; h.HumanID != self {
			h.Owner, h.Interests, h.LastSeen = false, nil, nil
		}
	}
}

// viewHumans lists the tenant's member HUM-* with the stored IdP picture
// (view-v1 §4.1; 010 T044): a file_id the WUI loads with GET /v1/files/{id}
// on this same tenant host, null = draw the deterministic default. Members
// of this tenant only; a store without the 010 tables lists none.
func viewHumans(rs store.Roster, now time.Time) []viewHuman {
	out := make([]viewHuman, 0, len(rs.Avatars))
	names := map[string]string{}
	owners := map[string]bool{}
	byID := make(map[string]store.Member, len(rs.Members))
	for _, m := range rs.Members {
		names[m.HumanID] = strings.TrimSpace(m.DisplayName)
		if (m.Role == rbac.BizOwner || slices.Contains(m.Roles, rbac.BizOwner)) && !m.Disabled { // 025 §10.4 A13: any role of the set
			owners[m.HumanID] = true
		}
		byID[m.HumanID] = m
	}
	for id, fid := range rs.Avatars {
		v := viewHuman{HumanID: id}
		if fid != "" {
			f := fid
			v.AvatarFileID = &f
		}
		if n := names[id]; n != "" {
			v.DisplayName = &n
		}
		v.Owner = owners[id]
		if m, ok := byID[id]; ok {
			if s := strings.TrimSpace(m.Interests); s != "" {
				v.Interests = &s
			}
			if !m.LastSeen.IsZero() {
				at := rfc(m.LastSeen)
				v.LastSeen = &at
			}
		}
		if st, ok := rs.Statuses[id]; ok && st.Live(now) {
			v.Status = toViewStatus(st)
		}
		out = append(out, v)
	}
	/* newest member first, by the HUM-<n> the hub hands out in order
	   (so HUM-10 before HUM-2, which a plain string sort gets backwards). */
	sort.Slice(out, func(i, j int) bool { return humNumber(out[i].HumanID) > humNumber(out[j].HumanID) })
	return out
}

// humNumber is the <n> of a HUM-<n> member id; 0 for anything else (a 010 id
// such as HUM-google-sub-1@t1 keeps a stable a-z position at the tail).
func humNumber(id string) int {
	rest, ok := strings.CutPrefix(id, "HUM-")
	if !ok {
		return 0
	}
	n := 0
	for _, r := range rest {
		if r < '0' || r > '9' {
			return 0
		}
		n = n*10 + int(r-'0')
	}
	return n
}

// handleViewChannels is view-v1 §4.2 / channels-v1 §5.2: every default,
// created and seen channel, with unread against the reader's read= cursors.
func (s *Server) handleViewChannels(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	reads, ok := parseReadMarks(r.URL.Query()["read"])
	if !ok {
		writeErr(w, http.StatusBadRequest, "bad_cursor", "read must be <channel>~<cursor from this API>")
		return
	}
	// CLE-77889: the reader's own lines are never unread for them (store.OwnLine)
	hum, member := s.readerID(r, t.ID)
	var rows []store.ChannelStat
	err := errChannelsDoor
	if member {
		rows, err = s.viewChannelStats(r.Context(), t.ID, reads, hum) // SPL-9231: with the #issues row
	}
	if err == nil {
		rows, err = s.visibleChannels(r.Context(), t.ID, hum, rows)
	}
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "channels unavailable")
		return
	}
	out := make([]viewChannel, 0, len(rows))
	for _, c := range rows {
		out = append(out, s.toViewChannel(c))
	}
	writeJSON(w, http.StatusOK, channelsBody{Channels: out})
}

// parseReadMarks reads the read=<channel>~<cursor> marks, keyed by the
// normalized channel; false when one is malformed.
func parseReadMarks(marks []string) (map[string]store.ReadMark, bool) {
	reads := map[string]store.ReadMark{}
	for _, rd := range marks {
		id, cur, ok := strings.Cut(rd, "~")
		at, msgID, err := decCursor(cur)
		if !ok || err != nil {
			return nil, false
		}
		reads[store.NormalizeChannel(id)] = store.ReadMark{At: at, MsgID: msgID}
	}
	return reads, true
}

// errChannelsDoor is a reader lookup that failed: the listing fails closed.
var errChannelsDoor = errors.New("channels: reader unavailable")

// visibleChannels is the read door (rdb 0028): a created channel the reader
// is not in is omitted entirely - not greyed out, not listed as joinable. Its
// name and description are as private as its messages.
func (s *Server) visibleChannels(ctx context.Context, tenant, hum string, rows []store.ChannelStat) ([]store.ChannelStat, error) {
	if hum == "" {
		return rows, nil
	}
	mine, err := s.readerChannels(ctx, tenant, hum)
	if err != nil {
		return nil, err
	}
	in := map[string]bool{}
	for _, c := range mine {
		in[c] = true
	}
	kept := rows[:0]
	for _, c := range rows {
		if store.ChannelPublic(c.ChannelID) || in[c.ChannelID] {
			kept = append(kept, c)
		}
	}
	return kept, nil
}

// viewChannel is one row of GET /v1/view/channels.
type viewChannel struct {
	Channel           string         `json:"channel"`
	Name              string         `json:"name"`
	Description       string         `json:"description"`
	MembersOpenInvite bool           `json:"members_open_invite"`
	Default           bool           `json:"default"`
	RetentionDays     int            `json:"retention_days"`
	CreatedBy         string         `json:"created_by"`
	CreatedAt         *string        `json:"created_at"`
	Count             int            `json:"count"`
	LastTS            *string        `json:"last_ts"`
	LastCursor        *string        `json:"last_cursor"`
	Unread            int            `json:"unread"`
	Members           channelMembers `json:"members"`
}

type channelMembers struct {
	Agents  int `json:"agents"`
	Boxes   int `json:"boxes"`
	Posters int `json:"posters"`
}

func (s *Server) toViewChannel(c store.ChannelStat) viewChannel {
	v := viewChannel{Channel: c.ChannelID, Name: c.Name, Description: c.Description, MembersOpenInvite: c.MembersOpenInvite, Default: c.Default, CreatedBy: c.CreatedBy,
		RetentionDays: int(s.retention(c.ChannelID) / (24 * time.Hour)), Count: c.Count, Unread: c.Unread,
		Members: channelMembers{Agents: c.Agents, Boxes: c.Boxes, Posters: c.Posters}}
	if !c.LastAt.IsZero() {
		ts, cur := rfc(c.LastAt), encCursor(c.LastAt, c.LastMsgID)
		v.LastTS, v.LastCursor = &ts, &cur
	}
	/* a channel created seconds ago has no message yet, and the
	   client ranks it by this. Rows arrive newest activity first (the store
	   sorts them); created_at is what makes an EMPTY new channel rank. */
	if !c.CreatedAt.IsZero() {
		at := rfc(c.CreatedAt)
		v.CreatedAt = &at
	}
	return v
}

type viewTopic struct {
	TaskID       string         `json:"task_id"`
	ParentTaskID *string        `json:"parent_task_id"`
	Channel      *string        `json:"channel"`
	FirstTS      string         `json:"first_ts"`
	LastTS       string         `json:"last_ts"`
	Count        int            `json:"count"`
	Kinds        map[string]int `json:"kinds"`
	Participants []string       `json:"participants"`
	Subject      string         `json:"subject"`
	// Priority 1..5, 3 when nobody set it (spec 150 3.3): the store reads it
	// in the list's own statement (TopicRow.Priority).
	Priority int `json:"priority,omitempty"`
	topicPauseFields
	// Tags are the topic's tag slugs, sorted (spec 196 2.4), read in the
	// list's own statement (TopicRow.Tags); absent when untagged.
	Tags []string `json:"tags,omitempty"`
	// BoxPins are the topic's own box pins, sorted (spec 164 11.3), read in
	// the list's own statement (TopicRow.BoxPins); [] = no topic pin.
	BoxPins []string `json:"box_pins"`
	// per_topic=N only: the topic's newest N messages, exactly
	// GET /v1/view/topics/{task_id}?order=desc&limit=N, and that read's next.
	Messages     *[]viewMsg `json:"messages,omitempty"`
	MessagesNext *string    `json:"messages_next,omitempty"`
	// dm_counts=true only: the reader's per-peer DM unread and total
	// (view_dm_counts.go), so the DM seed needs no per_topic page.
	DM *viewDMCounts `json:"dm,omitempty"`
	// channel=issues only (SPL-9231): the topic's issue, so the WUI links to
	// it with no second request.
	IssueKey   string `json:"issue_key,omitempty"`
	IssueTitle string `json:"issue_title,omitempty"`
}

// Typed envelopes for the hottest view reads (channels, topics, one topic
// page), instead of map[string]any: json encodes a struct through a cached
// field encoder with no map allocation and no per-key interface boxing.
type channelsBody struct {
	Channels []viewChannel `json:"channels"`
}

type topicsBody struct {
	Topics []viewTopic `json:"topics"`
	Next   *string     `json:"next"`
	// since= only (view_delta.go): true = only the changed topics, false =
	// the full page.
	Delta     *bool    `json:"delta,omitempty"`
	GoneTasks []string `json:"gone_tasks,omitempty"`
	GoneMsgs  []string `json:"gone_msgs,omitempty"`
	// Sync is the hub's clock at this read as a cursor: the next since= may
	// start here, so a change already caught up is not sent again.
	Sync *string `json:"sync,omitempty"`
	// dm=true&peer=<agent> only (dm_pointers.go): the channel lines between
	// the reader and that agent, as pointers into their topics. Omitted
	// while there are none.
	Pointers []viewMsg `json:"pointers,omitempty"`
}

type topicBody struct {
	TaskID   string    `json:"task_id"`
	Messages []viewMsg `json:"messages"`
	Next     *string   `json:"next"`
	// The topic's archive stamp (specs/041), on a read that is not an
	// after= poll: a topic read by its id answers while archived, and the
	// WUI marks it (t1 8fb802cd). Absent = live.
	ArchivedAt string `json:"archived_at,omitempty"`
	ArchivedBy string `json:"archived_by,omitempty"`
	// The topic's priority 1..5 (spec 150 3.3), on a read that is not an
	// after= poll.
	Priority int `json:"priority,omitempty"`
	// The topic's pause (spec 179 6.1), on a read that is not an after=
	// poll: Paused is absent on a poll, false or true otherwise.
	Paused      *bool  `json:"paused,omitempty"`
	PausedAt    string `json:"paused_at,omitempty"`
	PausedBy    string `json:"paused_by,omitempty"`
	PauseReason string `json:"pause_reason,omitempty"`
	// The topic's tag slugs, sorted (spec 196 2.4), on a read that is not
	// an after= poll; absent when untagged.
	Tags []string `json:"tags,omitempty"`
	// An issue's topic (SPL-9231), on a read that is not an after= poll: the
	// issue and the opening line derived from it (issue_channel.go).
	Issue   *topicIssue   `json:"issue,omitempty"`
	Opening *topicOpening `json:"opening,omitempty"`
}

// topicPauseFields are a topic list row's pause (spec 179 6.1): paused
// always, who, when and why while paused. The store reads them in the
// list's own statement (TopicRow.Pause), so they cost no round trip.
type topicPauseFields struct {
	Paused      bool   `json:"paused"`
	PausedAt    string `json:"paused_at,omitempty"`
	PausedBy    string `json:"paused_by,omitempty"`
	PauseReason string `json:"pause_reason,omitempty"`
}

func pauseFields(p store.TopicPause) topicPauseFields {
	if !p.Paused() {
		return topicPauseFields{}
	}
	return topicPauseFields{Paused: true, PausedAt: rfc(p.PausedAt), PausedBy: p.PausedBy, PauseReason: p.Reason}
}

// perTopicMax caps per_topic: a page of viewLimitMax topics at this many
// messages each is the most one read returns.
const perTopicMax = 50

// perTopicWanted reads per_topic= (0 = not asked). false = it answered 400.
func perTopicWanted(w http.ResponseWriter, r *http.Request) (int, bool) {
	v := r.URL.Query().Get("per_topic")
	if v == "" {
		return 0, true
	}
	n, err := strconv.Atoi(v)
	if err != nil || n < 1 || n > perTopicMax {
		writeErr(w, http.StatusBadRequest, "bad_json", "per_topic must be 1.."+strconv.Itoa(perTopicMax))
		return 0, false
	}
	return n, true
}

func (s *Server) handleViewTopics(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	q := r.URL.Query()
	if store.NormalizeChannel(q.Get("channel")) == store.ChannelIssues { // SPL-9231: one topic per issue
		s.listIssueTopics(w, r, t)
		return
	}
	sq := store.TopicQuery{Channel: store.NormalizeChannel(q.Get("channel")), Agent: q.Get("agent"),
		Roots: true, NoIssues: true, Limit: viewLimit(r) + 1, Now: s.o.Now()} // specs/039: issue talk stays in its issue
	// No map[string]*bool literal per request: parse the two tri-state flags directly.
	if !parseTriBool(w, q.Get("roots"), "roots", &sq.Roots) || !parseTriBool(w, q.Get("dm"), "dm", &sq.DM) ||
		!topicTagsQuery(w, q, &sq) { // spec 196 #4B: tag=a,b
		return
	}
	if p := q.Get("peer"); p != "" { // DMs: an agent id or <id>@<box> (view-v1 §4.3)
		id, box, _ := strings.Cut(p, "@")
		if !msg.ValidID(id) || (box != "" && !msg.ValidBoxID(box)) {
			writeErr(w, http.StatusBadRequest, "bad_json", "peer must be <agent-id> or <agent-id>@<box-id>")
			return
		}
		sq.Agent, sq.AgentBox = id, box
	}
	// The read door (rdb 0028, privacy.go): a signed-in reader sees the
	// channels it is in plus the DMs it is an end of, and nothing else. This
	// used to run only under dm=true, so an unfiltered list handed every
	// topic of the tenant - DMs included - to any member.
	hum, ok := s.readerID(r, t.ID)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	// specs/054 (owner 18597eaa: "no of course"): an act-as clone never opens
	// the person's DMs. The DM-list surfaces (dm=true, peer=<id>) refuse it; the
	// unfiltered list already drops DMs the reader is not an end of, and a clone
	// is an end of none.
	// Perf round 4 G7: where the store can, the gate rides the walk's batch
	// (listTopics); a since= delta reads before the walk, so it keeps the
	// gate in front.
	cloneGate := ""
	if sq.DM || q.Get("peer") != "" {
		if _, fused := s.o.Store.(topicsCloneGate); fused && hum != "" && q.Get("since") == "" {
			cloneGate = hum
		} else if s.readerIsActAsClone(r.Context(), t.ID, hum) {
			writeActAsNoDM(w)
			return
		}
	}
	if sq.DM { // dm=true is the explicit "only my DMs" filter, on top of it
		sq.Viewer = hum
	}
	if !s.readerScope(w, r, t.ID, hum, &sq) {
		return
	}
	s.listTopics(w, r, t, sq, cloneGate)
}

// topicsCloneGate runs the act-as clone gate and the topic walk in one batch
// (perf round 4 G7, store.Postgres.ViewTopicsUnlessClone): a live clone gets
// clone=true and no rows.
type topicsCloneGate interface {
	ViewTopicsUnlessClone(ctx context.Context, tenant, reader string, q store.TopicQuery) (rows []store.TopicRow, clone bool, err error)
}

// writeActAsNoDM is the act-as clone's refusal of every DM-list surface.
func writeActAsNoDM(w http.ResponseWriter) {
	writeErr(w, http.StatusForbidden, "actas_no_dm", "acting-as sessions cannot open direct messages")
}

// GET /v1/view/topics/{task_id}/children (view-v1 §4.5).
func (s *Server) handleViewChildren(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	task := r.PathValue("task_id")
	if !uuidRe.MatchString(task) {
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return
	}
	hum, ok := s.readerID(r, t.ID)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	// A parent you cannot read does not exist, so neither do its children -
	// listing them would leak the subjects of a private channel by uuid.
	switch ok, found, err := s.canReadTopic(r.Context(), t.ID, task, hum); {
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	case found && !ok:
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return
	}
	sq := store.TopicQuery{Parent: task, Limit: viewLimit(r) + 1, Now: s.o.Now()}
	if !s.readerScope(w, r, t.ID, hum, &sq) {
		return
	}
	s.listTopics(w, r, t, sq, "")
}

// readerScope loads hum's channel allow-list into sq. false = it answered.
func (s *Server) readerScope(w http.ResponseWriter, r *http.Request, tenant, hum string, sq *store.TopicQuery) bool {
	if hum == "" {
		return true
	}
	chans, err := s.readerChannels(r.Context(), tenant, hum)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return false
	}
	sq.Reader, sq.ReaderChannels = hum, chans
	return true
}

// listTopics pages one topic-list query (§4.3 shape) with the before= cursor.
// cloneGate, when set, is the reader the walk's batch refuses if it is a live
// act-as clone (topicsCloneGate); the caller sets it only without since=.
func (s *Server) listTopics(w http.ResponseWriter, r *http.Request, t store.Tenant, sq store.TopicQuery, cloneGate string) {
	per, ok := perTopicWanted(w, r)
	if !ok {
		return
	}
	counts, reads, ok := dmCountsWanted(w, r)
	if !ok {
		return
	}
	ts, ok := parseTopicSort(w, r) // SPL-9668: sort=priority covers the whole list
	band := 0
	if !ok || !listCursor(w, r, ts, &sq, &band) {
		return
	}
	sq.Lobby = s.o.LobbyTaskID // specs/041: archived topics leave every list
	body, ok := s.deltaScope(w, r, t, &sq)
	if !ok {
		return
	}
	// read false: a delta with no change reads nothing
	var rows []store.TopicRow
	var clone bool
	var err error
	next := lastNext
	if ts.prio && body.Delta == nil { // a since= read is no page: the reader places each row
		rows, clone, err = s.readTopicsByPriority(r.Context(), t.ID, sq, cloneGate, ts, band)
		next = prioNext
	} else {
		rows, clone, err = s.readTopics(r.Context(), t.ID, sq, cloneGate, body.Delta == nil || !*body.Delta || len(sq.TaskIDs) > 0)
	}
	if err == nil && clone {
		writeActAsNoDM(w)
		return
	}
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	out, nextCur := topicsPageBy(rows, sq.Limit, next)
	lv, err := s.lockViewFor(r.Context(), t.ID, sq.Reader)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	out = lv.keepTopics(out, s.o.LobbyTaskID) // the box owner lock (row B5)
	mod, err := s.moderation(r.Context(), t.ID, sq.Reader)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	out = mod.keepTopics(out) // specs/077 T016: a hidden opening message takes its topic row
	if per > 0 && !s.inlineMessages(w, r, t, sq, inlinePage{per: per, out: out, mod: mod, lv: lv}) {
		return
	}
	if counts && !s.attachDMCounts(w, r, t, sq, reads, out) {
		return
	}
	if !s.attachDMPointers(w, r, t, sq, mod, lv, &body) {
		return
	}
	if err := s.lobbyRow(r.Context(), t.ID, lv, sq, out); err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	body.Topics, body.Next = out, nextCur
	writeJSON(w, http.StatusOK, body)
}

// readTopics reads the page's rows: through the clone gate's batch when
// cloneGate is set, else ViewTopics; read false = a delta with no change,
// nothing is read. In shadow mode a sampled list reads the walk and the head
// read in one snapshot and serves the walk (shadowTopics).
func (s *Server) readTopics(ctx context.Context, tenant string, sq store.TopicQuery, cloneGate string, read bool) ([]store.TopicRow, bool, error) {
	if read && len(sq.TaskIDs) == 0 && s.heads.sampled() {
		if p, ok := s.o.Store.(topicsShadow); ok {
			if rows, clone, ok := s.shadowTopics(ctx, p, tenant, sq, cloneGate); ok {
				return rows, clone, nil
			}
		}
	}
	switch {
	case cloneGate != "":
		return s.o.Store.(topicsCloneGate).ViewTopicsUnlessClone(ctx, tenant, cloneGate, sq)
	case read:
		rows, err := s.o.Store.ViewTopics(ctx, tenant, sq)
		return rows, false, err
	}
	return nil, false, nil
}

// topicsPage is a page of rows as the topics body carries it: the limit is
// one past the page, so a full read cuts the extra row and names the next
// page's cursor.
func topicsPage(rows []store.TopicRow, limit int) ([]viewTopic, *string) {
	return topicsPageBy(rows, limit, lastNext)
}

// topicsPageBy is topicsPage with the sort's cursor (SPL-9668).
func topicsPageBy(rows []store.TopicRow, limit int, cursor func(store.TopicRow) string) ([]viewTopic, *string) {
	var next *string
	if len(rows) == limit {
		rows = rows[:limit-1]
		c := cursor(rows[len(rows)-1])
		next = &c
	}
	out := make([]viewTopic, 0, len(rows))
	for _, row := range rows {
		out = append(out, topicView(row))
	}
	return out, next
}

// Topic-head modes (SPOOL_HUB_TOPIC_HEADS, spec 099 5.1).
const (
	TopicHeadsOff    = "off"
	TopicHeadsShadow = "shadow"
	TopicHeadsOn     = "on"
)

// topicHeadShadowEvery is the topic_head_shadow counter's period.
const topicHeadShadowEvery = 10 * time.Minute

// topicsShadow is a store that reads the walk and the head read of one list
// in ONE snapshot (store.Postgres.ViewTopicsShadow); ok false = the head
// read does not apply there yet (no tables, tenant not backfilled).
type topicsShadow interface {
	ViewTopicsShadow(ctx context.Context, tenant string, q store.TopicQuery) (walk, head []store.TopicRow, ok bool, err error)
}

// shadowTopics is one shadowed list: the walk is served, the head read's
// page is compared with it as the hub's JSON bytes (topicsPage, encoded as
// writeJSON encodes it), and the result counted per shape. A live act-as
// clone is refused first (clone true), as the fused gate would. done false =
// the shadow read failed: it is logged and the caller reads the usual way.
func (s *Server) shadowTopics(ctx context.Context, p topicsShadow, tenant string, sq store.TopicQuery, cloneGate string) (rows []store.TopicRow, clone, done bool) {
	if cloneGate != "" && s.readerIsActAsClone(ctx, tenant, cloneGate) {
		return nil, true, true
	}
	walk, head, ok, err := p.ViewTopicsShadow(ctx, tenant, sq)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("shape", topicShape(sq)).Msg("topic_head_shadow_error")
		return nil, false, false
	}
	if ok {
		s.heads.compare(s.o.Log, s.o.Now(), tenant, topicShape(sq), sq.Limit, walk, head)
	}
	return walk, false, true
}

// topicShape names a list's route shape for the shadow's counters: the six
// lists the WUI sends (children, DMs, a channel, an agent's, all roots, all).
func topicShape(sq store.TopicQuery) string {
	switch {
	case sq.Parent != "":
		return "children"
	case sq.DM:
		return "dm"
	case sq.Channel != "":
		return "channel"
	case sq.Agent != "":
		return "agent"
	case !sq.Roots:
		return "all_flat"
	}
	return "all"
}

// headShadow samples the shadowed lists and counts them per shape.
type headShadow struct {
	on     bool
	sample int64
	n      atomic.Int64
	mu     sync.Mutex
	since  time.Time
	cells  map[string]*[2]int // shape -> compared, mismatched
}

func newHeadShadow(mode string, sample int) *headShadow {
	return &headShadow{on: mode == TopicHeadsShadow, sample: int64(max(sample, 1)), cells: map[string]*[2]int{}}
}

// sampled: this list is shadowed (1 in sample, shadow mode only).
func (h *headShadow) sampled() bool {
	return h != nil && h.on && (h.n.Add(1)-1)%h.sample == 0
}

// compare checks the two pages' bytes, logs topic_head_mismatch (the tenant,
// the shape and the page's task ids, never a body) for a difference, and
// counts it; every topicHeadShadowEvery it logs topic_head_shadow per shape.
func (h *headShadow) compare(log zerolog.Logger, now time.Time, tenant, shape string, limit int, walk, head []store.TopicRow) {
	mismatch := !bytes.Equal(topicsPageJSON(walk, limit), topicsPageJSON(head, limit))
	if mismatch {
		log.Warn().Str("tenant", tenant).Str("shape", shape).Strs("walk_tasks", taskIDs(walk)).
			Strs("head_tasks", taskIDs(head)).Msg("topic_head_mismatch")
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.since.IsZero() {
		h.since = now
	}
	c := h.cells[shape]
	if c == nil {
		c = &[2]int{}
		h.cells[shape] = c
	}
	c[0]++
	if mismatch {
		c[1]++
	}
	if now.Sub(h.since) < topicHeadShadowEvery {
		return
	}
	for sh, c := range h.cells {
		log.Info().Str("shape", sh).Int("compared", c[0]).Int("mismatched", c[1]).Msg("topic_head_shadow")
	}
	h.cells, h.since = map[string]*[2]int{}, now
}

// topicsPageJSON is the page of rows as the topics body's bytes.
func topicsPageJSON(rows []store.TopicRow, limit int) []byte {
	out, next := topicsPage(rows, limit)
	var buf bytes.Buffer
	json.NewEncoder(&buf).Encode(topicsBody{Topics: out, Next: next}) //nolint:errcheck // a bytes.Buffer
	return buf.Bytes()
}

func taskIDs(rows []store.TopicRow) []string {
	ids := make([]string, 0, len(rows))
	for _, r := range rows {
		ids = append(ids, r.TaskID)
	}
	return ids
}

// deltaScope applies since= (view_delta.go) to sq: a delta lists only the
// changed topics, with no page cursor. The body carries the delta flag and
// the gone lists; ok false = it answered.
func (s *Server) deltaScope(w http.ResponseWriter, r *http.Request, t store.Tenant, sq *store.TopicQuery) (topicsBody, bool) {
	var body topicsBody
	d, ok := parseTopicsDelta(w, r)
	if !ok || d == nil {
		return body, ok
	}
	a, err := s.readDelta(r.Context(), t.ID, *sq, d)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("topics since")
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return body, false
	}
	delta, sync := a != nil, encCursor(sq.Now, "sync")
	body.Delta, body.Sync = &delta, &sync
	if a != nil {
		sq.TaskIDs, sq.Limit = a.tasks, len(a.tasks)+1 // never a next page
		body.GoneTasks, body.GoneMsgs = a.goneTasks, a.goneMsgs
	}
	return body, true
}

// inlinePage is inlineMessages' page inputs (per, out) and its filters
// (mod, lv); out is filled in place.
type inlinePage struct {
	per int
	out []viewTopic
	mod modView
	lv  lockView
}

// inlineMessages fills each topic's newest per messages (per_topic=,
// CLE-34985): one read for the whole page where the WUI made one request per
// topic. The reader door is sq's, applied per message as ViewTopic applies
// it. false = it answered with an error.
func (s *Server) inlineMessages(w http.ResponseWriter, r *http.Request, t store.Tenant, sq store.TopicQuery, pg inlinePage) bool {
	per, out, mod, lv := pg.per, pg.out, pg.mod, pg.lv
	ids := make([]string, len(out))
	for i := range out {
		ids[i] = out[i].TaskID
	}
	var msgs map[string][]store.ViewMsg
	var react map[string][]store.StoredReaction
	var err error
	if b, ok := s.o.Store.(store.TopicsMessager); ok {
		msgs, react, err = b.ViewTopicsMessages(r.Context(), t.ID, store.TopicsMsgQuery{TaskIDs: ids, PerTopic: per + 1,
			Reader: sq.Reader, ReaderChannels: sq.ReaderChannels, HideArchivedIn: s.o.LobbyTaskID, Now: sq.Now})
	} else {
		msgs, react = map[string][]store.ViewMsg{}, map[string][]store.StoredReaction{}
		for _, id := range ids {
			var rows []store.ViewMsg
			if rows, err = s.o.Store.ViewTopic(r.Context(), t.ID, store.TopicMsgQuery{TaskID: id, Desc: true, Limit: per + 1,
				Reader: sq.Reader, ReaderChannels: sq.ReaderChannels, HideArchived: id == s.o.LobbyTaskID && id != "", Now: sq.Now}); err != nil {
				break
			}
			msgs[id] = rows
			mids := make([]string, len(rows))
			for i := range rows {
				mids[i] = rows[i].MsgID
			}
			var rr map[string][]store.StoredReaction
			if rr, err = s.o.Store.ReactionsFor(r.Context(), t.ID, mids); err != nil {
				break
			}
			for k, v := range rr {
				react[k] = v
			}
		}
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("topics per_topic")
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return false
	}
	for i := range out {
		rows := msgs[out[i].TaskID]
		if len(rows) > per {
			rows = rows[:per]
			c := encCursor(rows[per-1].ReceivedAt, rows[per-1].MsgID)
			out[i].MessagesNext = &c
		}
		rows = mod.keepMsgs(lv.keepMsgs(rows))
		vs := viewMsgsIn(rows, react, out[i].TaskID)
		mod.markMsgs(rows, vs)
		out[i].Messages = &vs
	}
	return true
}

func topicView(row store.TopicRow) viewTopic {
	v := viewTopic{TaskID: row.TaskID, FirstTS: rfc(row.FirstAt), LastTS: rfc(row.LastAt),
		Count: row.Count, Kinds: map[string]int{}, Priority: row.Priority, topicPauseFields: pauseFields(row.Pause), Tags: row.Tags,
		BoxPins: boxList(row.BoxPins)}
	if row.Channel != "" {
		c := row.Channel
		v.Channel = &c
	}
	if row.Parent != "" { // the hub-envelope field (channels-v1 §2), never v:1
		p := row.Parent
		v.ParentTaskID = &p
	}
	for _, k := range row.Kinds {
		v.Kinds[k]++
	}
	// Dedup the (small) party list by scanning what is kept, not with a
	// throwaway map[string]bool allocated for every one of up to 50 topics on a
	// topics page.
	v.Participants = make([]string, 0, len(row.Parties))
	for _, p := range row.Parties {
		dup := false
		for _, q := range v.Participants {
			if q == p {
				dup = true
				break
			}
		}
		if !dup {
			v.Participants = append(v.Participants, p)
		}
	}
	sort.Strings(v.Participants)
	var first struct {
		Body string `json:"body"`
	}
	if json.Unmarshal(row.FirstMsg, &first) == nil {
		v.Subject = subject(first.Body)
	}
	return v
}

// subject is the first line of body, at most subjectMax runes.
func subject(body string) string {
	line, _, _ := strings.Cut(body, "\n")
	line = strings.TrimSpace(line)
	if utf8.RuneCountInString(line) > subjectMax {
		line = string([]rune(line)[:subjectMax])
	}
	return line
}

type viewDelivery struct {
	ToBox string `json:"to_box"`
	State string `json:"state"`
}

type viewMsg struct {
	Cursor     string `json:"cursor"`
	ReceivedAt string `json:"received_at"`
	// DB payload cut 4: env leaves out sig, an empty msg.files and a
	// msg.task_id equal to the topic's (trimEnv). The WUI defaults each one.
	Env json.RawMessage `json:"env"`
	// Omitted when it is exactly the default [box-wui sent] (viewDeliveries);
	// [] stays [] - a message with no delivery at all is not the default.
	Deliveries *[]viewDelivery `json:"deliveries,omitempty"`
	// specs/032 §2.1: omitted entirely while the message has never been
	// edited, so a reload renders the marker exactly as the live frame does.
	EditedAt string `json:"edited_at,omitempty"`
	EditedBy string `json:"edited_by,omitempty"`
	Revision int    `json:"revision,omitempty"`
	// rdb 0034. Always present: 0 and 1 are both real values.
	IsParent int `json:"is_parent"`
	// rdb 0037. Omitted while nobody has added an emoji (DB payload cut 4:
	// the WUI reads it as []). The same field is on an is_parent 0 reply and
	// an is_parent 1 opening message.
	Reactions []viewReaction `json:"reactions,omitempty"`
	// rdb 0040 / specs/036 FR-011: the HUM-* the hub verified typed this
	// line at the agent's terminal. Omitted when the agent wrote it.
	TypedBy string `json:"typed_by,omitempty"`
	// Spec 068 (rdb 0110): the responsible seat, <id>@<box>. Omitted while
	// nobody is responsible.
	Responsible string `json:"responsible,omitempty"`
	// Spec 067 (rdb 0112): the channel topic a DM is about, and the DM a
	// channel copy mirrors. Browser only, never in a box envelope (dm_ref.go).
	// Omitted while unset.
	RefTaskID string `json:"ref_task_id,omitempty"`
	MirrorOf  string `json:"mirror_of,omitempty"`
	// Spec 042 "Note to self" (rdb 0278): a person's post tagged only to its
	// author; the WUI marks it. Omitted on every other line.
	NoteToSelf bool `json:"note_to_self,omitempty"`
	// SPL-952 (rdb 0060): the kind as set after sending. Omitted while it was
	// never changed; the envelope then carries the truth.
	Kind      string `json:"kind,omitempty"`
	KindSetAt string `json:"kind_set_at,omitempty"`
	KindSetBy string `json:"kind_set_by,omitempty"`
	// SPL-1024 (rdb 0069, move-v1 §5): a moved row's place now and its home.
	// All omitted while the row is at home; the envelope then carries the
	// truth. Channel / TaskID / ParentTaskID win over the envelope's.
	Channel          *string `json:"channel,omitempty"`
	TaskID           string  `json:"task_id,omitempty"`
	ParentTaskID     *string `json:"parent_task_id,omitempty"`
	MovedAt          string  `json:"moved_at,omitempty"`
	MovedBy          string  `json:"moved_by,omitempty"`
	MovedFromChannel *string `json:"moved_from_channel,omitempty"`
	MovedFromTask    string  `json:"moved_from_task,omitempty"`
	// specs/077 T016 (rdb 0128): a moderator's read of a hidden message.
	// Everyone else's read leaves the message out. Omitted while not hidden.
	Hidden bool `json:"hidden,omitempty"`
	// Spec 212 5.1 (rdb 0423): the message's own tag slugs, sorted. Omitted
	// while untagged.
	Tags []string `json:"tags,omitempty"`
	// GET /v1/view/messages only (message_tag_reads.go): the title of the
	// message's topic, "" when it has none (the lobby).
	TopicTitle *string `json:"topic_title,omitempty"`
}

// topicDoorReader reads the topic door's aggregate and the page in one batch
// (perf round 4 G7, store.Postgres.ViewTopicDoor): the door rides the page's
// round trip. may decides before anything past the page is read; ok=false =
// refused, and no rows come back.
type topicDoorReader interface {
	ViewTopicDoor(ctx context.Context, tenant string, q store.TopicMsgQuery,
		may func(store.TopicAccess) (bool, error)) (a store.TopicAccess, ok bool, rows []store.ViewMsg, err error)
}

func (s *Server) handleViewTopic(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	task := r.PathValue("task_id")
	door, fused := s.o.Store.(topicDoorReader)
	hum, ok := s.viewTopicReader(w, r, t.ID, task, fused)
	if !ok {
		return
	}
	sq, ok := s.topicQuery(w, r, t.ID, task, hum)
	if !ok {
		return
	}
	rows, next, a, ok := s.topicPage(w, r, t.ID, task, hum, sq, door)
	if !ok {
		return
	}
	if rows, ok = s.lockedRows(w, r, t.ID, hum, rows); !ok {
		return
	}
	rows, mod, ok := s.moderatedRows(w, r, t.ID, hum, rows, sq)
	if !ok {
		return
	}
	react, err := s.rowReactions(r.Context(), t.ID, rows)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", task).Msg("reactions")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return
	}
	body := topicBody{TaskID: task, Messages: viewMsgsIn(rows, react, task), Next: next}
	mod.markMsgs(rows, body.Messages)
	if sq.AfterAt.IsZero() && task != s.o.LobbyTaskID && !s.topicArchiveStamp(w, r, t.ID, &body) {
		return
	}
	if sq.AfterAt.IsZero() && (!s.topicPriorityStamp(w, r, t.ID, a.Priority, &body) || !s.topicPauseStamp(w, r, t.ID, door != nil, a.Pause, &body) ||
		!s.topicTagsStamp(w, r, t.ID, door != nil, a.Tags, &body)) {
		return
	}
	if sq.AfterAt.IsZero() && rowsInIssues(rows) {
		if _, err := s.issueStamp(r.Context(), t.ID, task, &body); err != nil { // SPL-9231
			writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
			return
		}
	}
	writeJSON(w, http.StatusOK, body)
}

// viewTopicReader is the HUM-* reading task: with the fused door (fused)
// only the reader's id, since the door is asked inside the page's batch
// (topicPage); otherwise topicReader answers the door here. false has
// answered.
func (s *Server) viewTopicReader(w http.ResponseWriter, r *http.Request, tenant, task string, fused bool) (string, bool) {
	if fused {
		return s.topicReaderID(w, r, tenant, task)
	}
	return s.topicReader(w, r, tenant, task)
}

// topicQuery is the page query of a topic read: its window, and the reader
// hum's channels. false has answered (500, or topicWindow's refusal).
func (s *Server) topicQuery(w http.ResponseWriter, r *http.Request, tenant, task, hum string) (store.TopicMsgQuery, bool) {
	// specs/041: the lobby feed leaves its archived cards out; any other
	// topic read by its id answers even while archived (the Archive view).
	sq := store.TopicMsgQuery{TaskID: task, Limit: viewLimit(r) + 1, Now: s.o.Now(),
		HideArchived: s.o.LobbyTaskID != "" && task == s.o.LobbyTaskID}
	if hum != "" {
		mine, err := s.readerChannels(r.Context(), tenant, hum)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
			return sq, false
		}
		sq.Reader, sq.ReaderChannels = hum, mine
	}
	if rf := topicWindow(r.URL.Query(), &sq); rf != nil {
		writeErr(w, rf.status, rf.token, rf.detail)
		return sq, false
	}
	return sq, true
}

// topicPage reads one page of task: through door when the store fuses the
// door into the page's batch (door != nil), else the plain ViewTopic. It
// trims the look-ahead row into the next cursor; a is the door as the fused
// read took it (its priority and pause; zero = not read). false has
// answered (404 refused or empty, 500).
func (s *Server) topicPage(w http.ResponseWriter, r *http.Request, tenant, task, hum string,
	sq store.TopicMsgQuery, door topicDoorReader) (rows []store.ViewMsg, next *string, a store.TopicAccess, ok bool) {
	var err error
	if door != nil {
		var may bool
		a, may, rows, err = door.ViewTopicDoor(r.Context(), tenant, sq, func(a store.TopicAccess) (bool, error) {
			return s.topicDoor(r.Context(), tenant, task, a, hum)
		})
		if err == nil && !may {
			// 404, never 403, as topicReader answers it.
			writeErr(w, http.StatusNotFound, "not_found", "no such topic")
			return nil, nil, a, false
		}
	} else {
		rows, err = s.o.Store.ViewTopic(r.Context(), tenant, sq)
	}
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return nil, nil, a, false
	}
	if len(rows) == 0 && sq.AfterAt.IsZero() && sq.BeforeAt.IsZero() && task != s.o.LobbyTaskID {
		s.emptyTopicAnswer(w, r, tenant, task, hum) // the lobby exists before its first post (wui-live-ws.md §1)
		return nil, nil, a, false
	}
	if len(rows) == sq.Limit {
		rows = rows[:sq.Limit-1]
		c := encCursor(rows[len(rows)-1].ReceivedAt, rows[len(rows)-1].MsgID)
		next = &c
	}
	return rows, next, a, true
}

// emptyTopicAnswer answers the first page of a task with no readable message:
// an issue's topic exists from the issue's creation (SPL-9231), a moved one
// says where it went (spec 169 W5, channel_move.go), anything else is 404.
func (s *Server) emptyTopicAnswer(w http.ResponseWriter, r *http.Request, tenant, task, hum string) {
	if !s.issueTopicEmpty(w, r, tenant, task) && !s.topicMovedAnswer(w, r, tenant, task, hum) {
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
	}
}

// lockedRows is a topic page without the messages a box owner lock hides
// from hum (row B5: the lobby's, since any other such topic reads 404).
// false has answered 500.
func (s *Server) lockedRows(w http.ResponseWriter, r *http.Request, tenant, hum string, rows []store.ViewMsg) ([]store.ViewMsg, bool) {
	lv, err := s.lockViewFor(r.Context(), tenant, hum)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return nil, false
	}
	return lv.keepMsgs(rows), true
}

// topicArchiveStamp sets body's archive stamp (specs/041); false has
// answered 500.
func (s *Server) topicArchiveStamp(w http.ResponseWriter, r *http.Request, tenant string, body *topicBody) bool {
	at, by, err := s.o.Store.TopicArchived(r.Context(), tenant, body.TaskID, s.o.LobbyTaskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", body.TaskID).Msg("topic archived")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return false
	}
	if !at.IsZero() {
		body.ArchivedAt, body.ArchivedBy = rfc(at), by
	}
	return true
}

// topicReader is the read door of one topic (rdb 0028, privacy.go): it
// answers the reader ("" with the door off); false has written the refusal.
// Only rbac.TopicsRead - a TENANT-wide role - stood here before, so knowing
// a task_id was enough to read another member's DM or a channel you were
// never in.
func (s *Server) topicReader(w http.ResponseWriter, r *http.Request, tenant, task string) (string, bool) {
	hum, ok := s.topicReaderID(w, r, tenant, task)
	if !ok {
		return "", false
	}
	switch ok, found, err := s.canReadTopic(r.Context(), tenant, task, hum); {
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return "", false
	case found && !ok:
		// 404, never 403: a refusal that distinguishes "not yours" from "no
		// such topic" confirms the topic exists to someone who may not
		// know that (owner's call: a non-member cannot learn it exists).
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return "", false
	}
	return hum, true
}

// topicReaderID is topicReader before its door: the task id's shape and the
// reader. false has written the refusal.
func (s *Server) topicReaderID(w http.ResponseWriter, r *http.Request, tenant, task string) (string, bool) {
	if !uuidRe.MatchString(task) {
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return "", false
	}
	hum, ok := s.readerID(r, tenant)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return "", false
	}
	return hum, true
}

// viewRefusal is a 4xx answer of a view read.
type viewRefusal struct {
	status        int
	token, detail string
}

// topicWindow reads order= and the cursor that belongs to it into sq:
// after= is the oldest-first catch-up cursor, before= pages newest-first
// windows backwards (view-v1 §4.4).
func topicWindow(q url.Values, sq *store.TopicMsgQuery) *viewRefusal {
	switch q.Get("order") {
	case "", "asc":
	case "desc":
		sq.Desc = true
	default:
		return &viewRefusal{http.StatusBadRequest, "bad_json", "order must be asc or desc"}
	}
	if c := q.Get("after"); c != "" {
		if sq.Desc {
			return &viewRefusal{http.StatusBadRequest, "bad_json", "after is for order=asc; use before with order=desc"}
		}
		at, id, err := decCursor(c)
		if err != nil {
			return &viewRefusal{http.StatusBadRequest, "bad_cursor", "after is not a cursor from this API"}
		}
		sq.AfterAt, sq.AfterID = at, id
	}
	if c := q.Get("before"); c != "" {
		if !sq.Desc {
			return &viewRefusal{http.StatusBadRequest, "bad_json", "before is for order=desc; use after with order=asc"}
		}
		at, id, err := decCursor(c)
		if err != nil {
			return &viewRefusal{http.StatusBadRequest, "bad_cursor", "before is not a cursor from this API"}
		}
		sq.BeforeAt, sq.BeforeID = at, id
	}
	return nil
}

// rowReactions reads the reactions of rows in one call (none for no rows).
func (s *Server) rowReactions(ctx context.Context, tenant string, rows []store.ViewMsg) (map[string][]store.StoredReaction, error) {
	if len(rows) == 0 {
		return map[string][]store.StoredReaction{}, nil
	}
	ids := make([]string, len(rows))
	for i := range rows {
		ids[i] = rows[i].MsgID
	}
	return s.o.Store.ReactionsFor(ctx, tenant, ids)
}

// envNames reports whether the canonical envelope env carries channel ch.
// A box reply into a channel topic is stored in that channel (channelOf) but
// its signed envelope names none, so the view emits the row's channel beside
// it: without it the WUI read every desk answer in a channel as a DM and
// raised that agent's DM badge on a DM that holds nothing (CLE-77845, prd
// csitea 2026-10-01). Canonical JSON has no whitespace, and a "channel" key
// inside a string is escaped, so a byte match is exact.
func envNames(env []byte, ch string) bool {
	return bytes.Contains(env, []byte(`"channel":"`+ch+`"`))
}

// viewMsgs is the §4.4 message list of rows, with their reactions, read
// outside one topic (every env keeps its msg.task_id).
func viewMsgs(rows []store.ViewMsg, react map[string][]store.StoredReaction) []viewMsg {
	return viewMsgsIn(rows, react, "")
}

// viewMsgsIn is viewMsgs for the rows of topic: an at-home row whose
// msg.task_id is topic leaves it out (the WUI defaults it to the topic's).
func viewMsgsIn(rows []store.ViewMsg, react map[string][]store.StoredReaction, topic string) []viewMsg {
	out := make([]viewMsg, 0, len(rows))
	for _, m := range rows {
		home := topic
		if m.Move.Moved() {
			home = ""
		}
		v := viewMsg{Cursor: encCursor(m.ReceivedAt, m.MsgID), ReceivedAt: rfc(m.ReceivedAt),
			Env: trimEnv(m.Env, home), Deliveries: viewDeliveries(m.Deliveries), IsParent: m.IsParent,
			TypedBy: m.TypedBy, Responsible: m.Responsible, RefTaskID: m.RefTaskID, MirrorOf: m.MirrorOf, NoteToSelf: m.NoteToSelf, Tags: m.Tags}
		if rs := groupReactions(react[m.MsgID]); len(rs) > 0 {
			v.Reactions = rs
		}
		if !m.EditedAt.IsZero() {
			v.EditedAt, v.EditedBy, v.Revision = rfc(m.EditedAt), m.EditedBy, m.Revision
		}
		if !m.KindSetAt.IsZero() {
			v.Kind, v.KindSetAt, v.KindSetBy = m.Kind, rfc(m.KindSetAt), m.KindSetBy
		}
		if mv := m.Move; mv.Moved() {
			ch, parent, home := mv.Channel, mv.ParentTaskID, mv.FromChannel
			v.Channel, v.TaskID, v.ParentTaskID = &ch, mv.TaskID, &parent
			v.MovedAt, v.MovedBy, v.MovedFromChannel, v.MovedFromTask = rfc(mv.At), mv.By, &home, mv.FromTask
		} else if ch := m.RowChannel; ch != "" && !envNames(m.Env, ch) {
			v.Channel = &ch
		}
		out = append(out, v)
	}
	return out
}

// viewDeliveries is ds for the view; nil (omitted) when ds is exactly the
// default of a WUI post nobody else receives, [box-wui sent], which the WUI
// puts back (utils/view-api.mjs DEFAULT_DELIVERY).
func viewDeliveries(ds []store.ViewDelivery) *[]viewDelivery {
	if len(ds) == 1 && ds[0].ToBox == WUIBox && ds[0].State == store.StateSent {
		return nil
	}
	out := make([]viewDelivery, 0, len(ds))
	for _, d := range ds {
		out = append(out, viewDelivery{ToBox: d.ToBox, State: d.State})
	}
	return &out
}

// trimEnv is the view's copy of a stored envelope (DB payload cut 4): no
// sig (the WUI never verifies it and deleted it on arrival), no empty
// msg.files, and no msg.task_id when it is topic ("" keeps it). Only the
// view JSON is trimmed: the stored row, the WS frame and the spool keep the
// signed envelope whole. An envelope it cannot read passes through as is.
//
// It rewrites env in one pass (perf round 4, G9) instead of decoding it into
// maps and encoding them back; trimEnvMap is that reference, byte for byte,
// and still handles what the one pass declines.
func trimEnv(env []byte, topic string) json.RawMessage {
	if b, ok := trimEnvFast(env, topic); ok {
		return b
	}
	return trimEnvMap(env, topic)
}

// envMember is one member of a JSON object: its raw key (quotes stripped)
// and its raw value.
type envMember struct{ key, val []byte }

// trimEnvFast is trimEnv without maps. It returns what json.Marshal of the
// trimmed maps returns - keys sorted, values compacted with HTML escaping -
// and declines (false) a document that is not valid JSON, not an object, or
// has an object (top or msg) with a repeated key or a key that is not plain
// printable ASCII free of <, > and &.
func trimEnvFast(env []byte, topic string) (json.RawMessage, bool) {
	if !json.Valid(env) {
		return nil, false
	}
	var topBuf, msgBuf [16]envMember
	top, ok := envMembers(topBuf[:0], env)
	if !ok {
		return nil, false
	}
	out := make([]byte, 0, len(env))
	out = append(out, '{')
	for _, m := range top {
		if string(m.key) == "sig" {
			continue
		}
		if len(out) > 1 {
			out = append(out, ',')
		}
		out = append(append(append(out, '"'), m.key...), '"', ':')
		if string(m.key) != "msg" || m.val[0] != '{' {
			out = appendCompactHTML(out, m.val)
			continue
		}
		inner, ok := envMembers(msgBuf[:0], m.val)
		if !ok {
			return nil, false
		}
		out = append(out, '{')
		first := true
		for _, f := range inner {
			if string(f.key) == "files" && string(f.val) == "[]" ||
				string(f.key) == "task_id" && topic != "" && envStringIs(f.val, topic) {
				continue
			}
			if !first {
				out = append(out, ',')
			}
			first = false
			out = append(append(append(out, '"'), f.key...), '"', ':')
			out = appendCompactHTML(out, f.val)
		}
		out = append(out, '}')
	}
	return append(out, '}'), true
}

// envMembers appends the members of the object obj (valid JSON) to ms,
// sorted by key; false when obj is not an object or a key is repeated or
// not plain (see trimEnvFast).
func envMembers(ms []envMember, obj []byte) ([]envMember, bool) {
	i := envSkipWS(obj, 0)
	if i >= len(obj) || obj[i] != '{' {
		return nil, false
	}
	for i = envSkipWS(obj, i+1); i < len(obj) && obj[i] == '"'; {
		end := envSkipValue(obj, i)
		key := obj[i+1 : end-1]
		for _, b := range key {
			if b < 0x20 || b > 0x7e || b == '"' || b == '\\' || b == '<' || b == '>' || b == '&' {
				return nil, false
			}
		}
		at := envSkipWS(obj, envSkipWS(obj, end)+1) // past the ':'
		end = envSkipValue(obj, at)
		ms = append(ms, envMember{key: key, val: obj[at:end]})
		if i = envSkipWS(obj, end); i < len(obj) && obj[i] == ',' {
			i = envSkipWS(obj, i+1)
		}
	}
	slices.SortFunc(ms, func(a, b envMember) int { return bytes.Compare(a.key, b.key) })
	for k := 1; k < len(ms); k++ {
		if bytes.Equal(ms[k-1].key, ms[k].key) {
			return nil, false
		}
	}
	return ms, true
}

// envStringIs: the JSON value v is a string that decodes to s.
func envStringIs(v []byte, s string) bool {
	if len(v) < 2 || v[0] != '"' {
		return false
	}
	if bytes.IndexByte(v, '\\') < 0 && utf8.Valid(v) {
		return string(v[1:len(v)-1]) == s
	}
	var id string
	return json.Unmarshal(v, &id) == nil && id == s
}

// appendCompactHTML appends the valid JSON value v as json.Marshal writes a
// json.RawMessage: whitespace outside strings dropped, <, >, &, U+2028 and
// U+2029 escaped.
func appendCompactHTML(dst, v []byte) []byte {
	const hex = "0123456789abcdef"
	inStr := false
	for i := 0; i < len(v); i++ {
		switch c := v[i]; {
		case c == '<' || c == '>' || c == '&':
			dst = append(dst, '\\', 'u', '0', '0', hex[c>>4], hex[c&0xF])
		case c == 0xE2 && i+2 < len(v) && v[i+1] == 0x80 && v[i+2]&^1 == 0xA8:
			dst = append(dst, '\\', 'u', '2', '0', '2', hex[v[i+2]&0xF])
			i += 2
		case inStr:
			dst = append(dst, c)
			if c == '\\' && i+1 < len(v) {
				i++
				dst = append(dst, v[i])
			} else if c == '"' {
				inStr = false
			}
		case c == ' ' || c == '\t' || c == '\n' || c == '\r':
		default:
			inStr = c == '"'
			dst = append(dst, c)
		}
	}
	return dst
}

// envSkipValue returns the index just past the JSON value at s[i]; s is valid.
func envSkipValue(s []byte, i int) int {
	depth := 0
	for j := i; j < len(s); j++ {
		switch s[j] {
		case '"':
			for j++; j < len(s) && s[j] != '"'; j++ {
				if s[j] == '\\' {
					j++
				}
			}
			if depth == 0 {
				return j + 1
			}
		case '{', '[':
			depth++
		case '}', ']':
			if depth == 0 {
				return j // a scalar ends at its object's or array's close
			}
			if depth--; depth == 0 {
				return j + 1
			}
		case ',', ':', ' ', '\t', '\n', '\r':
			if depth == 0 {
				return j
			}
		}
	}
	return len(s)
}

func envSkipWS(s []byte, i int) int {
	for i < len(s) && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r') {
		i++
	}
	return i
}

// trimEnvMap is trimEnv by decoding env into maps and encoding them back.
func trimEnvMap(env []byte, topic string) json.RawMessage {
	var e map[string]json.RawMessage
	if json.Unmarshal(env, &e) != nil {
		return env
	}
	delete(e, "sig")
	var m map[string]json.RawMessage
	if raw, ok := e["msg"]; ok && json.Unmarshal(raw, &m) == nil {
		if f, ok := m["files"]; ok && string(bytes.TrimSpace(f)) == "[]" {
			delete(m, "files")
		}
		var id string
		if t, ok := m["task_id"]; ok && topic != "" && json.Unmarshal(t, &id) == nil && id == topic {
			delete(m, "task_id")
		}
		if b, err := json.Marshal(m); err == nil {
			e["msg"] = b
		}
	}
	b, err := json.Marshal(e)
	if err != nil {
		return env
	}
	return b
}
