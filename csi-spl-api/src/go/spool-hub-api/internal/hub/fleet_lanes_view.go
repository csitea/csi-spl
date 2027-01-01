package hub

import (
	"cmp"
	"context"
	"net/http"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The live lanes view (spec 153 v1.0 section 3.3, build row B3, SPL-3158;
// owner HUM-10, prd t1 5e7b15c9, msgs 5949d68e and 5c7d1395): the active
// lanes of the operator workspace's fleet, each with its discussion and its
// issues, for the Monitoring page's Lanes tab (refreshed every minute).
//
//	GET /v1/operator/fleet-lanes?fleet=<fleet, default main>
//
// Who may: operatorReadCaller (operator_read.go), as fleet-tokens: the
// operator workspace's admin or product owner, or the operator service account. One tenant
// only: the operator workspace's lanes, topics and issues, never another
// tenant's; a lane whose topic is not one of its topics shows no title. A
// row's issues are its own (laneIssues, 3.39), never its topic's others.
//
// Active (decision P1) = state live AND a lane id (^[acgmoqu]-[0-9]{3}$) AND
// (token burn of agent_id under box_tag = agent_box within
// fleetLaneBurnFresh OR updated_at within fleetLaneWriteFresh). On a box
// whose tmux report is fresh, its window decides instead (3.41,
// lanes_tmux.go): Live with a window, no_window without one.

const (
	fleetLaneBurnFresh  = 15 * time.Minute
	fleetLaneWriteFresh = 60 * time.Minute
	// fleetLaneBurnLookback is how far back last_active is read.
	fleetLaneBurnLookback = fleetLaneWriteFresh
	fleetLanesFleet       = "main"
)

// laneIDRe is a lane's agent id (rdb 0155): the box row BOX-0 and the old
// upper-case ids are no lanes.
var laneIDRe = regexp.MustCompile(`^[acgmoqu]-[0-9]{3}$`)

type fleetLaneIssueJSON struct {
	Key    string `json:"key"`
	Status string `json:"status"`
	// spec 153 3.39: an R7 reviewer's row names the issue it reviews, the
	// author's, so the page reads "review of <key>"
	Review bool `json:"review,omitempty"`
	// spec 153 3.14: the issue's prio, 1 highest .. 5; absent for a key
	// the hub found no issue for (another prefix)
	Priority int `json:"priority,omitempty"`
}

type fleetLaneViewJSON struct {
	AgentID    string               `json:"agent_id"`
	AgentBox   string               `json:"agent_box"`
	Vendor     string               `json:"vendor"`
	Scope      string               `json:"scope"`
	TopicID    string               `json:"topic_id"`
	TopicTitle string               `json:"topic_title"`
	Issues     []fleetLaneIssueJSON `json:"issues"`
	// spec 153 3.12: the issue the lane came from; absent for none, never a guess
	OriginIssue *fleetLaneIssueJSON `json:"origin_issue,omitempty"`
	// spec 153 3.14 addendum: never absent; priority_source names the rule
	// that set it (lanePrio)
	Priority       int    `json:"priority"`
	PrioritySource string `json:"priority_source"`
	UpdatedAt      string `json:"updated_at"`
	AgeS           int64  `json:"age_s"`
	LastActive     string `json:"last_active"`
	// spec 153 3.11: a role seat names no topic and no issue by design
	RoleSeat bool `json:"role_seat,omitempty"`
	// spec 153 v1.3 3.8: live | paused (spec 179 3.4) | queued; a queued row's wait reason ("" =
	// waiting for room); the workspace the row belongs to, the last column
	State         string `json:"state"`
	Wait          string `json:"wait,omitempty"`
	Workspace     string `json:"workspace"`
	WorkspaceName string `json:"workspace_name"`
	// SPL-4421: the topic's channel, set only where the title is (same
	// door); "" for a DM, another workspace's topic or a withheld title
	TopicChannel string `json:"topic_channel"`
	// spec 153 3.31 (SPL-6817): a queued row's ask, its place in the
	// placer's line (n of queue_len, the orch role's askPositions, the
	// numbers do_spl_spawn_queue prints), its class and its discussion (the
	// topic whose priority orders it). prio_set: the reader may set that
	// discussion's priority here (PUT /v1/topics/{discussion}/priority);
	// else prio_lock says why not (queuedPrioLock*). Spec 153 3.34: a live
	// row too, its discussion its topic (liveDiscussion). prio_via "ask"
	// (SPL-8677): prio_set writes the ask's own priority instead,
	// PUT /v1/operator/fleet-asks/{ask_id}/priority (queuedPrioViaAsk).
	AskID      string `json:"ask_id,omitempty"`
	Position   int    `json:"position,omitempty"`
	QueueLen   int    `json:"queue_len,omitempty"`
	Class      string `json:"class,omitempty"`
	Discussion string `json:"discussion,omitempty"`
	PrioSet    bool   `json:"prio_set,omitempty"`
	PrioLock   string `json:"prio_lock,omitempty"`
	PrioVia    string `json:"prio_via,omitempty"`
	// spec 153 3.32 (SPL-6827): an ended lane's landed commit (state done
	// or feature) and the release that carries it (state feature)
	LandedSHA string `json:"landed_sha,omitempty"`
	Release   string `json:"release,omitempty"`
	// spec 153 3.41 (SPL-8683): an agent window its box reports with no
	// live or paused lane row: no topic, no issue
	NoLaneRow bool `json:"no_lane_row,omitempty"`
	// spec 153 3.8 (SPL-8006): a queued row's brief slug, the lane id it
	// has before it has an agent; the operator route only (a box's name for
	// its work, as the agent box: never on the workspace route, C40); and
	// the plain name of a running agent with no id (3.41.4)
	Brief string `json:"brief,omitempty"`
	// what lanesInstancePrio reads, never sent: the lane's topic, its own
	// key and the workspace whose issues that key numbers (its lane row's)
	prioTopic, prioKey, prioHome string
}

type fleetLanesViewJSON struct {
	AsOf  string              `json:"as_of"`
	Fleet string              `json:"fleet"`
	Lanes []fleetLaneViewJSON `json:"lanes"`
	// spec 153 3.41.2 (SPL-9611): each box's newest window report, [] for
	// none; the operator route only, absent (nil) on the workspace route (C40)
	Boxes []fleetLaneBoxJSON `json:"boxes,omitzero"`
}

func (s *Server) routeFleetLanes(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/operator/fleet-lanes", s.handleFleetLanesView)
	mux.HandleFunc("OPTIONS /v1/operator/fleet-lanes", s.operatorWorkspacesPreflight)
}

// GET /v1/operator/fleet-lanes?fleet=
func (s *Server) handleFleetLanesView(w http.ResponseWriter, r *http.Request) {
	tenant, a, _, ok := s.operatorReadCaller(w, r)
	if !ok {
		return
	}
	fleet := r.URL.Query().Get("fleet")
	if fleet == "" {
		fleet = fleetLanesFleet
	}
	if !store.FleetNameRe.MatchString(fleet) {
		writeErr(w, http.StatusBadRequest, "bad_query", "fleet must be a lowercase slug ([a-z0-9-], up to 32)")
		return
	}
	ended, ok := lanesEndedWindow(r.URL.Query().Get("ended"))
	if !ok {
		writeErr(w, http.StatusBadRequest, "bad_query", "ended must be whole hours, 0.."+strconv.Itoa(lanesEndedMax))
		return
	}
	reader := ""
	if a != nil {
		reader = a.hum
	}
	out, err := s.fleetLanesView(r.Context(), tenant, fleet, reader, ended)
	if err == nil {
		err = s.queuedPrioSettable(r, tenant, reader, out.Lanes) // 3.31
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("fleet", fleet).Msg("fleet lanes view")
		writeErr(w, http.StatusInternalServerError, "internal", "lane map unavailable")
		return
	}
	writeJSON(w, http.StatusOK, out)
}

// fleetLanesView reads the active lanes, the queued asks and the lanes that
// ended within the ended window (3.32), and fills their links and
// workspaces (3.8); reader is the member whose topic door decides the
// titles ("" = the service account).
func (s *Server) fleetLanesView(ctx context.Context, tenant, fleet, reader string, ended time.Duration) (fleetLanesViewJSON, error) {
	out, active, windows, burn, err := s.activeFleetLanesWindows(ctx, tenant, fleet)
	if err != nil {
		return out, err
	}
	queued, err := s.queuedLanes(ctx, tenant, fleet)
	if err != nil {
		return out, err
	}
	gone, err := s.endedFleetLanes(ctx, tenant, fleet, ended)
	if err != nil {
		return out, err
	}
	landed, err := s.laneLandings(ctx, tenant, gone, ended)
	if err != nil {
		return out, err
	}
	lanes := append(slices.Clone(active), gone...)
	titles, status, prefix, err := s.fleetLaneLinks(ctx, tenant, reader, append(laneLinkRows(lanes, queued), queuedLinkRows(queued)...))
	if err != nil {
		return out, err
	}
	elsewhere := []string{}
	for _, l := range laneLinkRows(lanes, queued) {
		if _, mine := titles[l.Topic]; !mine && l.Topic != "" {
			elsewhere = append(elsewhere, l.Topic)
		}
	}
	names, of, err := s.laneWorkspaces(ctx, tenant, elsewhere)
	if err != nil {
		return out, err
	}
	place := func(v *fleetLaneViewJSON, topic string) {
		v.Workspace = cmp.Or(of[topic], tenant)
		v.WorkspaceName = cmp.Or(names[v.Workspace], v.Workspace)
	}
	for _, l := range active { // ListFleetLanes order: newest write first
		v := fleetLaneRow(l, burn)
		s.laneRowLinks(&v, l, titles, status, prefix)
		v.prioHome = tenant
		liveDiscussion(&v, l, titles) // 3.34
		place(&v, l.Topic)
		out.Lanes = append(out.Lanes, v)
	}
	s.laneLiveIssueTopics(ctx, tenant, reader, active, of, out.Lanes)                     // spec 041 section 9
	out.Lanes = append(out.Lanes, windowOnlyRows(windows, burn, tenant, names)...)        // 3.41
	out.Lanes = append(out.Lanes, laneIdlessRows(out.Boxes, s.o.Now(), tenant, names)...) // 3.41.4
	others, err := s.otherWorkspacesOwnLanes(ctx, tenant, fleet, burn, names)
	if err != nil {
		return out, err
	}
	out.Lanes = append(out.Lanes, others...) // 3.17: every workspace's own lanes
	for _, q := range queued {               // the queue's order, after the lanes
		v := q.row
		v.Brief, v.Scope = q.brief, cmp.Or(v.Scope, q.brief) // SPL-8006: no summary, the slug names the work
		topic, mine := titles[q.topic]
		if mine {
			v.TopicTitle, v.TopicChannel = topic.Title, topic.Channel
		}
		v.Issues = laneIssues(store.FleetLane{IssueKey: q.issueKey}, prefix, status) // 3.31, 3.39: the ask's own key
		if _, here := titles[v.Discussion]; v.Discussion != "" && !here {
			v.PrioLock = queuedPrioLockElsewhere
		}
		place(&v, q.topic)
		out.Lanes = append(out.Lanes, v)
	}
	for _, l := range gone { // 3.32: newest end first, after the queue
		v := endedLaneRow(l, burn, landed)
		s.laneRowLinks(&v, l, titles, status, prefix)
		v.prioHome = tenant
		place(&v, l.Topic)
		out.Lanes = append(out.Lanes, v)
	}
	return out, s.lanesInstancePrio(ctx, out.Lanes)
}

// liveDiscussion is a live row's discussion and the reason its prio stays
// read only (spec 153 3.34; owner HUM-10, t1 202514b9, msg c25f5951: "also
// the live rows in the lanes must have setable priority"): a role seat is
// always 1 (lanePrio), a lane with no topic has no priority to set, a topic
// the reader does not open here is another workspace's. Every other row
// waits at queuedPrioLockOperator for queuedPrioSettable, the 3.31 rule.
func liveDiscussion(v *fleetLaneViewJSON, l store.FleetLane, titles map[string]store.DiscussionState) {
	if !laneNoTopic(l) {
		v.Discussion = l.Topic
	}
	_, here := titles[l.Topic]
	switch {
	case v.RoleSeat || agentid.IsRoleSeat(v.AgentID):
		v.PrioLock = livePrioLockRoleSeat
	case v.Discussion == "":
		v.PrioLock = queuedPrioLockNoDiscussion
	case !here:
		v.PrioLock = queuedPrioLockElsewhere
	default:
		v.PrioLock = queuedPrioLockOperator
	}
}

// laneRowLinks sets a lane row's topic title and channel (when the reader
// may open its topic), its issues and its origin issue.
func (s *Server) laneRowLinks(v *fleetLaneViewJSON, l store.FleetLane, titles map[string]store.DiscussionState,
	status map[int]store.FleetLaneIssue, prefix string) {
	if topic, mine := titles[l.Topic]; mine {
		v.TopicTitle, v.TopicChannel = topic.Title, topic.Channel
	}
	v.Issues = laneIssues(l, prefix, status)
	v.OriginIssue = laneOriginIssue(l.OriginIssue, prefix, status)
}

// activeFleetLanes is the answer's head (as_of, fleet, no lanes yet), the
// tenant's active lanes of fleet (decision P1, newest write first) and the
// token burn the rule read: the part the operator view (3.3) and the
// workspace view (3.6) share.
func (s *Server) activeFleetLanes(ctx context.Context, tenant, fleet string) (
	fleetLanesViewJSON, []store.FleetLane, map[[2]string]store.FleetTokenBucket, error) {
	out, active, _, burn, err := s.activeFleetLanesWindows(ctx, tenant, fleet)
	out.Boxes = nil // a box's name is for the operator view only
	return out, active, burn, err
}

// activeFleetLanesWindows is activeFleetLanes and the windows with no lane
// row (3.41) and, in the head, the boxes' reports, for the operator view.
func (s *Server) activeFleetLanesWindows(ctx context.Context, tenant, fleet string) (
	fleetLanesViewJSON, []store.FleetLane, []store.FleetLane, map[[2]string]store.FleetTokenBucket, error) {
	now := s.o.Now()
	out := fleetLanesViewJSON{AsOf: now.UTC().Format(time.RFC3339), Fleet: fleet, Lanes: []fleetLaneViewJSON{}}
	burn, err := s.fleetLaneBurn(ctx, now)
	if err != nil {
		return out, nil, nil, nil, err
	}
	active, windows, boxes, err := s.activeLanesWindows(ctx, tenant, fleet, burn)
	out.Boxes = boxes
	return out, active, windows, burn, err
}

// activeLanesBurnt is tenant's active lanes of fleet by the rule above, on a
// token burn already read (one read serves every workspace, 3.17).
func (s *Server) activeLanesBurnt(ctx context.Context, tenant, fleet string, burn map[[2]string]store.FleetTokenBucket) ([]store.FleetLane, error) {
	active, _, _, err := s.activeLanesWindows(ctx, tenant, fleet, burn)
	return active, err
}

// activeLanesWindows is activeLanesBurnt, a live row with no window state
// no_window among them, the reported windows with no lane row (3.41) and
// each box's newest report.
func (s *Server) activeLanesWindows(ctx context.Context, tenant, fleet string, burn map[[2]string]store.FleetTokenBucket) (
	[]store.FleetLane, []store.FleetLane, []fleetLaneBoxJSON, error) {
	now := s.o.Now()
	ls, err := s.o.Store.ListFleetLanes(ctx, tenant, fleet, now)
	if err != nil {
		return nil, nil, nil, err
	}
	reports := laneBoxReports(ls)
	wins := laneBoxWindows(reports)
	active := []store.FleetLane{}
	for _, l := range ls {
		if st, ok := laneActiveState(l, wins, burn, now); ok {
			l.State = st
			active = append(active, l)
		}
	}
	if err := s.laneTopicsFromIssues(ctx, tenant, active); err != nil {
		return nil, nil, nil, err
	}
	if err := s.laneDispatchTopics(ctx, tenant, active); err != nil {
		return nil, nil, nil, err
	}
	return active, laneWindowsOnly(ls, wins, now), laneBoxRows(reports), nil
}

// fleetLaneRow is one active lane's row before its links: no title, no issues.
func fleetLaneRow(l store.FleetLane, burn map[[2]string]store.FleetTokenBucket) fleetLaneViewJSON {
	v := fleetLaneViewJSON{AgentID: l.AgentID, AgentBox: l.AgentBox, Vendor: agentid.Kind(l.AgentID), Scope: l.Scope,
		State: l.State, TopicID: l.Topic, prioTopic: l.Topic, prioKey: l.IssueKey, Issues: []fleetLaneIssueJSON{}, UpdatedAt: l.UpdatedAt.UTC().Format(time.RFC3339), AgeS: int64(l.Age.Seconds()), RoleSeat: laneIsRoleSeat(l)}
	if b, ok := burn[[2]string{l.AgentBox, l.AgentID}]; ok {
		v.LastActive = b.Minute.UTC().Format(time.RFC3339)
		if b.Vendor != "" {
			v.Vendor = b.Vendor
		}
	}
	return v
}

// fleetLaneBurn is each (box_tag, agent_id)'s newest token-burn minute within
// the lookback; a store with no token burn answers none.
func (s *Server) fleetLaneBurn(ctx context.Context, now time.Time) (map[[2]string]store.FleetTokenBucket, error) {
	out := map[[2]string]store.FleetTokenBucket{}
	ft, ok := s.o.Store.(store.FleetTokenStore)
	if !ok {
		return out, nil
	}
	rows, err := ft.ListBuckets(ctx, now.Add(-fleetLaneBurnLookback), "")
	if err != nil {
		return nil, err
	}
	for _, b := range rows {
		k := [2]string{b.BoxTag, b.AgentID}
		if cur, seen := out[k]; !seen || b.Minute.After(cur.Minute) {
			out[k] = b
		}
	}
	return out, nil
}

// fleetLaneLinks reads, for the active lanes, the title and channel of each
// topic the reader may open in the tenant (absent: not the tenant's, gone,
// or closed to the reader), the status of each lane's own and origin issue
// and the tenant's issue key prefix. The issues a topic links are no lane's
// work (3.39), so they are not read.
func (s *Server) fleetLaneLinks(ctx context.Context, tenant, reader string, ls []store.FleetLane) (
	titles map[string]store.DiscussionState, status map[int]store.FleetLaneIssue, prefix string, err error) {
	titles, status = map[string]store.DiscussionState{}, map[int]store.FleetLaneIssue{}
	topics, numbers := []string{}, []int{}
	for _, l := range ls {
		if l.Topic != "" && !slices.Contains(topics, l.Topic) {
			topics = append(topics, l.Topic)
		}
		if n, ok := store.ParseIssueRef(l.IssueKey); ok {
			numbers = append(numbers, n)
		}
		if n, ok := store.ParseIssueRef(l.OriginIssue); ok {
			numbers = append(numbers, n)
		}
	}
	if is, ok := s.o.Store.(store.Issues); ok {
		if prefix, err = is.IssuePrefix(ctx, tenant); err != nil {
			return
		}
	}
	d, ok := s.issueDiscussionStore()
	if !ok || len(ls) == 0 {
		return
	}
	states, err := d.DiscussionStates(ctx, tenant, topics)
	if err != nil {
		return
	}
	for _, t := range topics {
		st := states[t]
		if st.State == "" || st.State == store.DiscussionGone {
			continue
		}
		may, _, rerr := s.canReadTopic(ctx, tenant, t, reader)
		if rerr != nil {
			err = rerr
			return
		}
		if may {
			titles[t] = st
		}
	}
	_, status, err = s.o.Store.FleetLaneIssues(ctx, tenant, nil, numbers)
	return
}

// laneReviewRe is a reviewer's brief heading, the scope of its lane row
// (spec 153 3.39): "R7 REVIEW (agy seat) of SPL-n ...", "SPL-n (...), R7
// reviewer: grok (cross-vendor), code review only", "the cross-vendor R7
// reviewer (agy, review only)", "R7 RE-review: claude". A lane that fixes R7
// notes ("R7 follow-ups") or builds "the R7 review queue" is no reviewer.
// Measured on 3998 brief headings: 1240 match; the 286 of them headed bug,
// feature, refactor, spec or docs, read by hand, are all reviewers.
var laneReviewRe = regexp.MustCompile(`(?i)\bR7 ([a-z-]+ ){0,4}(re-?)?review(er)?( \([^)]*\))?( of\b|:)|\bR7 ([a-z-]+ )?(re-?)?reviewer\b|\bcode review only\b`)

// laneIssues is what a lane works on (spec 153 3.39; owner HUM-10, csitea
// topic 283e1d2c: "I cannot track who does what"): its own key, and for a
// reviewer first the issue it reviews (its origin, else its own key),
// marked review. The other issues its topic links are the discussion's,
// not the lane's work, so they are not listed. A key of another prefix is
// listed as sent, with no status.
func laneIssues(l store.FleetLane, prefix string, status map[int]store.FleetLaneIssue) []fleetLaneIssueJSON {
	out := []fleetLaneIssueJSON{}
	if laneReviewRe.MatchString(l.Scope) {
		if i, ok := laneIssue(cmp.Or(l.OriginIssue, l.IssueKey), prefix, status); ok {
			i.Review = true
			out = append(out, i)
		}
	}
	if i, ok := laneIssue(l.IssueKey, prefix, status); ok && (len(out) == 0 || !strings.EqualFold(out[0].Key, i.Key)) {
		out = append(out, i)
	}
	return out
}

// laneIssue is one key as a row's issue, with its status when it numbers an
// issue of prefix; false for no key.
func laneIssue(key, prefix string, status map[int]store.FleetLaneIssue) (fleetLaneIssueJSON, bool) {
	n, ok := store.ParseIssueRef(key)
	if !ok || key == "" {
		return fleetLaneIssueJSON{}, false
	}
	if strings.EqualFold(key, store.IssueKey(prefix, n)) {
		return fleetLaneIssueJSON{Key: store.IssueKey(prefix, n), Status: status[n].Status, Priority: status[n].Priority}, true
	}
	return fleetLaneIssueJSON{Key: key}, true
}

// laneOriginIssue is a lane's origin issue with its status, nil for none; a
// key of another prefix goes as sent, with no status (as laneIssues).
func laneOriginIssue(key, prefix string, status map[int]store.FleetLaneIssue) *fleetLaneIssueJSON {
	if key == "" {
		return nil
	}
	if n, ok := store.ParseIssueRef(key); ok && strings.EqualFold(key, store.IssueKey(prefix, n)) {
		return &fleetLaneIssueJSON{Key: store.IssueKey(prefix, n), Status: status[n].Status, Priority: status[n].Priority}
	}
	return &fleetLaneIssueJSON{Key: key}
}

// Lane prio sources (spec 153 3.14 addendum; owner HUM-10, t1 af921177,
// msgs 0618e746 "each lane MUST have a priority", 62051f1a and 0b61a92a).
const (
	lanePrioIssue        = "issue"         // the highest of its live issues
	lanePrioRole         = "role"          // a role seat: the hub needs it to operate
	lanePrioTopic        = "discussion"    // no live issue: its topic's set prio (spec 177 4.2 item 1)
	lanePrioOwnerDefault = "owner_default" // neither a live issue with a prio nor a set topic prio
	lanePrioRoleSeat     = 1
	lanePrioDefault      = 3
)

// lanePrio is a lane's prio and its source, never absent: a role seat (3.11)
// is 1 whatever its issues; else the prio of its own issue (3.39) while it is
// live, not done or diss (archived ones are never read); else its topic's
// explicit topic_priorities prio (topic, 1..5; 0 = none set), e.g. an
// owner's urgent topic before an issue is filed (spec 177 4.2 item 1,
// SPL-7103); else the owner's default 3. The origin issue is where the lane
// came from, not its work, so it does not count.
func lanePrio(role bool, issues []store.FleetLaneIssue, topic int) (int, string) {
	if role {
		return lanePrioRoleSeat, lanePrioRole
	}
	best := 0
	for _, i := range issues {
		live := i.Status != store.IssueDone && i.Status != store.IssueDiss
		if live && i.Priority > 0 && (best == 0 || i.Priority < best) {
			best = i.Priority
		}
	}
	if best > 0 {
		return best, lanePrioIssue
	}
	if topic >= store.TopicPriorityMin && topic <= store.TopicPriorityMax {
		return topic, lanePrioTopic
	}
	return lanePrioDefault, lanePrioOwnerDefault
}

// lanesInstancePrio sets every row's prio and its source (lanePrio) for the
// whole instance, not for the workspace that reads it (owner HUM-10, t1
// af921177, msg 767fa777: "the priority should be global for the WHOLE
// cloud instance , not a particular workspace !!!"): a lane's issue is its
// own key in the workspace of its lane row (3.39: the other issues its topic
// links are not its work), and its topic's set prio is read in any
// workspace, whoever reads and whatever the row shows. So one lane has one
// prio on both routes and in every workspace's view. One issue read per
// home workspace, never one per row (C62).
func (s *Server) lanesInstancePrio(ctx context.Context, ls []fleetLaneViewJSON) error {
	topics, homes, keyOf, err := s.lanePrioRefs(ctx, ls)
	if err != nil {
		return err
	}
	wss := []string{}
	if ws, listed := s.o.Store.(store.OperatorWorkspaces); listed && len(topics) > 0 {
		all, err := ws.ListWorkspaces(ctx)
		if err != nil {
			return err
		}
		for _, w := range all {
			if w.ArchivedAt.IsZero() {
				wss = append(wss, w.ID)
			}
		}
	}
	for _, v := range ls { // a home with no workspace list, in row order
		if _, ok := homes[v.prioHome]; ok && !slices.Contains(wss, v.prioHome) {
			wss = append(wss, v.prioHome)
		}
	}
	status := map[string]map[int]store.FleetLaneIssue{}
	for _, w := range wss {
		if len(homes[w]) == 0 {
			continue
		}
		if _, status[w], err = s.o.Store.FleetLaneIssues(ctx, w, nil, homes[w]); err != nil {
			return err
		}
	}
	topicPrio, err := s.lanesTopicPrio(ctx, wss, topics)
	if err != nil {
		return err
	}
	for i, v := range ls {
		if v.State == laneStateQueued {
			continue // 3.31: the ask's own effective prio, the one its position ranks by (queuedLanes)
		}
		issues := []store.FleetLaneIssue{}
		if n, ok := keyOf[i]; ok {
			issues = append(issues, status[v.prioHome][n])
		}
		ls[i].Priority, ls[i].PrioritySource = lanePrio(v.RoleSeat || agentid.IsRoleSeat(v.AgentID), issues, topicPrio[strings.ToLower(v.prioTopic)])
	}
	return nil
}

// lanesTopicPrio is the explicit prio of each topic someone set, in any of
// wss (a topic id is a uuid, so it lives in one; the highest wins should two
// answer), keyed by the lower case id; an unset topic is absent, never the
// default (SetTopicPriorities). One read per workspace, never one per row.
func (s *Server) lanesTopicPrio(ctx context.Context, wss, topics []string) (map[string]int, error) {
	out := map[string]int{}
	ps, ok := s.o.Store.(store.TopicPriorityStore)
	if !ok || len(topics) == 0 {
		return out, nil
	}
	for _, w := range wss {
		set, err := ps.SetTopicPriorities(ctx, w, topics)
		if err != nil {
			return nil, err
		}
		for task, p := range set {
			k := strings.ToLower(task)
			if cur, seen := out[k]; !seen || p < cur {
				out[k] = p
			}
		}
	}
	return out, nil
}

// lanePrioRefs is what lanesInstancePrio reads: the rows' topics, each home
// workspace's own key numbers, and each row's own key number (by row index),
// a key of another prefix than its home's left out.
func (s *Server) lanePrioRefs(ctx context.Context, ls []fleetLaneViewJSON) (
	topics []string, homes map[string][]int, keyOf map[int]int, err error) {
	topics, homes, keyOf = []string{}, map[string][]int{}, map[int]int{}
	prefixes := map[string]string{}
	is, hasIssues := s.o.Store.(store.Issues)
	for i, v := range ls {
		if v.prioTopic != "" && !slices.Contains(topics, v.prioTopic) {
			topics = append(topics, v.prioTopic)
		}
		n, ok := store.ParseIssueRef(v.prioKey)
		if !ok || !hasIssues || v.prioHome == "" {
			continue
		}
		prefix, seen := prefixes[v.prioHome]
		if !seen {
			if prefix, err = is.IssuePrefix(ctx, v.prioHome); err != nil {
				return
			}
			prefixes[v.prioHome] = prefix
		}
		if strings.EqualFold(v.prioKey, store.IssueKey(prefix, n)) {
			keyOf[i] = n
			homes[v.prioHome] = append(homes[v.prioHome], n)
		}
	}
	return
}
