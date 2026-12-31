package store

import (
	"bytes"
	"cmp"
	"context"
	"crypto/ed25519"
	"fmt"
	"slices"
	"sort"
	"sync"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
)

// Memory is an in-process Store for unit tests (003 Assumptions: memory
// allowed in tests; production is Postgres). Same semantics as Postgres.
type Memory struct {
	// shareGate: nil = no cluster share gate in SetRoster (cluster_share_gate.go)
	shareGate *shareGateConf

	mu       sync.Mutex
	tenants  map[string]Tenant
	pins     map[[2]string]*memPin
	history  []memHist
	boxes    map[[2]string]time.Time
	roster   map[[2]string][]string
	seats    map[[3]string]time.Time // rdb 0107: (tenant, box, agent) -> seated_at
	messages map[[2]string]*Message
	// specs/032: every body a message has had, oldest first, per (tenant, msg).
	revisions map[[2]string][]MessageRevision
	// SPL-952: every kind change of a message, oldest first, per (tenant, msg).
	kindChanges map[[2]string][]KindChange
	// rdb 0037: emoji rows per (tenant, msg), in the order they were added.
	reactions map[[2]string][]memReaction
	leases    map[[3]string]memLease   // rdb 0094 fleet_leases
	lanes     map[[3]string]FleetLane  // rdb 0096 fleet_lanes
	aliases   map[[3]string]AgentAlias // rdb 0101 agent_id_aliases
	asks      map[[3]string]FleetAsk   // rdb 0097 fleet_asks
	odPools   map[[2]string]OdPool     // rdb 0183 od_pool (tenant, fleet)
	readMarks map[[3]string]ReadMark   // rdb 0098 read_marks (tenant, member, key)
	chMove    channelMoveMemory        // spec 169: rdb 0249 redirects, 0250 copied_from
	// rdb 0104 (spec 062): flow_watches (tenant, task, member) -> since and
	// flow_events (tenant, member, msg_id); written by InsertMessage.
	flowWatches map[[3]string]time.Time
	flowEvents  map[[3]string]memFlowEvent
	deliveries  map[[3]string]*memDelivery
	seq         int
	hum         memHumans               // humans_memory.go, guarded by mu
	ch          memChannels             // channels_memory.go, guarded by mu
	pay         memPayments             // payments_memory.go, guarded by mu
	hosts       map[string]TenantHost   // tenant_hosts.go, guarded by mu
	keys        memKeys                 // human_keys_memory.go, guarded by mu
	events      memEvents               // human_events_memory.go, guarded by mu
	operators   map[[3]string]time.Time // box_operators.go (rdb 0040), guarded by mu
	iss         memIssues               // issues.go (rdb 0047), guarded by mu
	fb          memFallbacks            // fallback_memory.go (rdb 0067), guarded by mu
	liveAcks    map[[3]string]LiveAck   // live_acks.go (rdb 0186), guarded by mu
	cal         memCalendar             // calendar_memory.go (rdb 0125), guarded by mu
	hrs         memHours                // hours_memory.go (rdb 0151), guarded by mu
	realm       memRealm                // personal_memory.go (rdb 0168), guarded by mu
	anyMoved    bool                    // message_move.go (rdb 0069): a row was ever moved
	// sender_allow.go (rdb 0188): (tenant, agent) -> its sender list, guarded by mu
	senders map[[2]string]memSenderList
	// tenant_settings.go (rdb 0074): tenants.default_locale, guarded by mu
	tenantLocale map[string]string
	// tenant_settings.go (rdb 0410): tenants.doc_locales, guarded by mu
	docLocales map[string][]string
	// session_revocations.go (rdb 0148): per-human session cut-offs, guarded by mu
	revokedAt map[string]time.Time
	// tenant_settings.go (rdb 0109): vendor split, guarded by mu. Missing = the default.
	agentSplit map[string]AgentSplit
	// agent_split_kind.go (rdb 0163): tenant -> kind -> row, guarded by mu. Missing = the default.
	splitKinds map[string]map[string]SplitKind
	// review_policy.go (rdb 0352, spec 115 section 13): tenant -> policy, guarded by mu. Missing = the default.
	reviewPolicy map[string]ReviewPolicy
	// agent_model.go (rdb 0309, spec 184 H1): model overrides and box readings, guarded by mu.
	agentModels memAgentModels
	// spec 127 H1 / 159 T1 (vendor_keys.go): tenant -> kind -> sealed key, and the audit.
	vendorKeys     map[string]map[string]memVendorKey
	vendorKeyAudit []memVendorKeyAudit
	// spec 127 H2 / 159 T5 (vendor_key_lease.go): approved key boxes, and the metered fall-back switch.
	vendorKeyBoxes    map[[2]string]bool
	vendorKeyFallback map[string]bool
	pinX25519         map[[2]string]string // rdb 0235: the box key desk's age recipient
	// marketing_switch.go (rdb 0129): marketing turned on, guarded by mu. Missing = off.
	marketingOn map[string]bool
	marketing   *memMarketing // rdb 0187 (spec 090, SPL-1634): see marketing_memory.go
	gcal        *memGcal      // rdb 0217 (spec 149 B2, SPL-3170): see gcal_memory.go
	dedicated   *memDedicated // rdb 0219 (spec 144 T002, SPL-3182): see dedicated_memory.go
	contacts    *memContacts  // rdb 0226 (spec 154 B2, SPL-3447): see personal_contacts_memory.go
	// file_streams_memory.go (rdb 0237, spec 160 B2, SPL-3888), guarded by mu
	fileStreams *memFileStreams
	// file_stream_globs_memory.go (rdb 0242, spec 160 B9, SPL-4294), guarded by mu
	fileStreamGlobs *memFileStreamGlobs
	// lane_console.go (rdb 0263, spec 153 3.20, SPL-4810), guarded by mu
	laneConsole map[laneConsoleKey]*LaneConsole
	// log_events_memory.go (rdb 0240, spec 162 B3, SPL-4167), guarded by mu
	logEvents *memLogEvents
	// marketing_metrics_memory.go (rdb 0244, spec 163 B1, SPL-4250), guarded by mu
	mktMetrics *memMarketingMetrics
	// box_join_switch.go (rdb 0170): spec 108 joins turned on, guarded by mu. Missing = off.
	boxJoinOn map[string]bool
	// operator_workspaces.go (rdb 0230): spec 158 fleet seating on, guarded by mu. Missing = off.
	fleetSeating map[string]bool
	// roadmap_switch.go (rdb 0162): roadmap turned public, guarded by mu. Missing = internal.
	roadmapPublic map[string]bool
	// fleet_load.go (rdb 0118): the fleet load target, guarded by mu. Missing = the default.
	fleetLoad map[string]FleetLoadStored
	wake      memWake // wake.go (spec 059 S1), its own lock
	// operator_workspaces.go (rdb 0115): operator_audit rows, guarded by mu
	opAudit []OperatorAudit
	// agent_caps_memory.go (rdb 0212): tenant -> vendor -> cap, guarded by mu
	agentCaps map[string]map[string]memCap
	// box_locks_memory.go (rdb 0213): box locks and their audit, guarded by mu
	boxLocks *memBoxLocks
	// use_minutes_memory.go (rdb 0289, SPL-5709): hours of use, guarded by mu
	use *memUse
	// topic_priority_memory.go (rdb 0215): (tenant, task) -> priority, guarded by mu
	topicPrio map[[2]string]TopicPriority
	// dm_agents.go (rdb 0228, spec 151): the agents added to a DM, nil until
	// the first add; guarded by mu
	dmAgents map[memDMAgentKey]DMAgent
	// channel_box_pins.go (rdb 0246, spec 164 B1): (tenant, channel) -> its
	// sorted boxes, nil until the first pin; guarded by mu
	chBoxPins map[[2]string][]string
	// topic_box_pins.go (rdb 0448, spec 164 D1): (tenant, task) -> its
	// sorted boxes, nil until the first pin; guarded by mu
	topicBoxPins map[[2]string][]string
	// channel_invites.go (rdb 0231, spec 025 section 11): pending channel
	// rows of an invited address -> added_by, nil until the first add; guarded by mu
	chInvites map[memChannelInviteKey]string
	// box_locks_expected.go: cnf hub.box_locks_expected, read without mu
	expectLocks expectedBoxLocks
	// operator_flag.go (rdb 0116): the flagged operator workspace, "" = none; guarded by mu
	operatorTenant string
	// join_tokens.go (rdb 0119): agent join tokens by hash, guarded by mu
	joins map[string]*JoinToken
	// wsdoc_status_prompt.go (SPL-7642): seeded prompt docs by tenant, guarded by mu
	promptDocs map[string][]memPromptDoc
	// clock is the wall clock MemberRole checks access_until against; nil =
	// time.Now. Tests set it to step across an instant without sleeping.
	clock func() time.Time
}

// now reads s.clock, or time.Now when no clock is set.
func (s *Memory) now() time.Time {
	if s.clock != nil {
		return s.clock()
	}
	return time.Now()
}

type memPin struct {
	pub     ed25519.PublicKey
	revoked bool
	lastOp  time.Time
	// mode is the box mode a join recorded (rdb 0170); "" = none.
	mode string
}

type memHist struct {
	tenant, box, reason string
	pub                 ed25519.PublicKey
	at                  time.Time
}

type memDelivery struct {
	state      string
	receivedAt time.Time
	expiresAt  time.Time
	seq        int
	sentAt     time.Time
	acked      bool // rdb 0100 acked_at IS NOT NULL
}

// NewMemory returns an empty in-memory store.
func NewMemory() *Memory {
	return &Memory{
		tenants: map[string]Tenant{}, pins: map[[2]string]*memPin{},
		boxes: map[[2]string]time.Time{}, roster: map[[2]string][]string{},
		seats:     map[[3]string]time.Time{},
		agentCaps: map[string]map[string]memCap{},
		messages:  map[[2]string]*Message{}, deliveries: map[[3]string]*memDelivery{},
		revisions: map[[2]string][]MessageRevision{},
	}
}

func (s *Memory) CreateTenant(_ context.Context, t Tenant) error {
	if err := normalizeTenant(&t); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if old, ok := s.tenants[t.ID]; ok {
		if !bytes.Equal(old.RootPubKey, t.RootPubKey) {
			return ErrConflict
		}
		return nil
	}
	if s.purgedLocked(t.ID) {
		return ErrConflict // a purged id is retired (rdb 0322)
	}
	if s.projectHeldLocked(t.ID, t.ProjectID) {
		return ErrConflict
	}
	t.BoughtAt = t.BoughtAt.UTC()
	s.tenants[t.ID] = t
	if !t.FleetSeatingOff {
		if s.fleetSeating == nil {
			s.fleetSeating = map[string]bool{}
		}
		s.fleetSeating[t.ID] = true
	}
	s.ch.seedLocked(t.ID, s.now().UTC())
	return nil
}

func (s *Memory) GetTenant(_ context.Context, id string) (Tenant, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	t, ok := s.tenants[id]
	if !ok {
		return Tenant{}, ErrNotFound
	}
	return t, nil
}

func (s *Memory) SetBillingStatus(_ context.Context, id, status string) error {
	if !billing.ValidStatus(status) {
		return fmt.Errorf("invalid billing_status %q", status)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	t, ok := s.tenants[id]
	if !ok {
		return ErrNotFound
	}
	t.BillingStatus = status
	s.tenants[id] = t
	return nil
}

func (s *Memory) PutPin(_ context.Context, tenant, box string, pub ed25519.PublicKey, force bool, opTS, now time.Time) error {
	opTS = opTS.Truncate(time.Microsecond) // timestamptz precision: compare like Postgres stores
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return ErrNotFound
	}
	k := [2]string{tenant, box}
	reason := "pin"
	if p, ok := s.pins[k]; ok {
		if bytes.Equal(p.pub, pub) && !p.revoked {
			return nil
		}
		if !force {
			return ErrConflict
		}
		if !p.lastOp.IsZero() && !opTS.After(p.lastOp) {
			return ErrStale
		}
		reason = "force"
	}
	if s.keyLiveElsewhere(tenant, box, pub) {
		return ErrKeyLive
	}
	cp := append(ed25519.PublicKey(nil), pub...)
	s.pins[k] = &memPin{pub: cp, lastOp: opTS}
	s.history = append(s.history, memHist{tenant: tenant, box: box, reason: reason, pub: cp, at: now})
	return nil
}

// keyLiveElsewhere is Postgres.keyLiveElsewhere under s.mu: pub is the live
// key of another box of any workspace, box-wui aside (spec 108 3.1, 3.2).
func (s *Memory) keyLiveElsewhere(tenant, box string, pub ed25519.PublicKey) bool {
	for k, p := range s.pins {
		if !p.revoked && k[1] != wuiBox && k != [2]string{tenant, box} && bytes.Equal(p.pub, pub) {
			return true
		}
	}
	return false
}

func (s *Memory) RevokePin(_ context.Context, tenant, box string, opTS, now time.Time) error {
	opTS = opTS.Truncate(time.Microsecond) // timestamptz precision: compare like Postgres stores
	s.mu.Lock()
	defer s.mu.Unlock()
	p, ok := s.pins[[2]string{tenant, box}]
	if !ok {
		return ErrNotFound
	}
	if p.revoked {
		return nil
	}
	if !p.lastOp.IsZero() && !opTS.After(p.lastOp) {
		return ErrStale
	}
	p.revoked, p.lastOp = true, opTS
	s.history = append(s.history, memHist{
		tenant: tenant, box: box, reason: "revoke",
		pub: append(ed25519.PublicKey(nil), p.pub...), at: now,
	})
	return nil
}

func (s *Memory) GetPin(_ context.Context, tenant, box string) (ed25519.PublicKey, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	p, ok := s.pins[[2]string{tenant, box}]
	if !ok || p.revoked {
		return nil, ErrNotFound
	}
	return p.pub, nil
}

// PinHistoryKeys implements Store.
func (s *Memory) PinHistoryKeys(_ context.Context, tenant, box string) ([]ed25519.PublicKey, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []ed25519.PublicKey
	for _, h := range s.history {
		if h.tenant == tenant && h.box == box && !slices.ContainsFunc(out, func(k ed25519.PublicKey) bool { return k.Equal(h.pub) }) {
			out = append(out, h.pub)
		}
	}
	return out, nil
}

func (s *Memory) ListPins(_ context.Context, tenant string) ([]Pin, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []Pin
	for k, p := range s.pins {
		if k[0] == tenant && !p.revoked {
			out = append(out, Pin{BoxID: k[1], PubKey: p.pub})
		}
	}
	slices.SortFunc(out, func(a, b Pin) int { return cmp.Compare(a.BoxID, b.BoxID) }) // BoxID is unique per tenant: no ties
	return out, nil
}

func (s *Memory) TouchBox(_ context.Context, tenant, box string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.boxes[[2]string{tenant, box}] = now
	return nil
}

func (s *Memory) SetRoster(ctx context.Context, tenant, box string, agents []string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if t, ok := s.tenants[tenant]; ok && t.SeatsBots > 0 &&
		overBotCap(t.SeatsBots, s.countBotsLocked(tenant), s.roster[[2]string{tenant, box}], agents) {
		return ErrSeatQuota
	}
	if err := s.vendorCapGateLocked(tenant, box, agents, now); err != nil {
		return err // spec 147: after the bot seat cap, as Postgres
	}
	if err := s.clusterShareGateLocked(ctx, tenant, box, agents, now); err != nil {
		return err
	}
	if _, ok := s.boxes[[2]string{tenant, box}]; !ok {
		s.boxes[[2]string{tenant, box}] = time.Time{} // the row, no hello (Postgres: last_hello_at NULL)
	}
	a := append([]string(nil), agents...)
	slices.Sort(a)
	had := map[string]bool{}
	for _, id := range s.roster[[2]string{tenant, box}] {
		had[id] = true
	}
	for _, id := range a {
		if !had[id] { // rdb 0107: the id entered the roster, a new holder's seat
			s.seats[[3]string{tenant, box, id}] = now
		}
	}
	s.roster[[2]string{tenant, box}] = a
	s.clearAgentRun(tenant, box) // rdb 0153: the new rows are unreported
	return nil
}

// seatsLocked is the box's agents' seated_at (ViewBox.SeatedAt); nil = none.
func (s *Memory) seatsLocked(k [2]string) map[string]time.Time {
	var out map[string]time.Time
	for _, id := range s.roster[k] {
		if at, ok := s.seats[[3]string{k[0], k[1], id}]; ok {
			if out == nil {
				out = map[string]time.Time{}
			}
			out[id] = at
		}
	}
	return out
}

func (s *Memory) Roster(_ context.Context, tenant string) (map[string][]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string][]string{}
	for k, a := range s.roster {
		if k[0] == tenant && len(a) > 0 {
			out[k[1]] = append([]string(nil), a...)
		}
	}
	return out, nil
}

func (s *Memory) InsertMessage(_ context.Context, m Message) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.insertMessageLocked(m)
}

// insertMessageLocked is InsertMessage under s.mu (InsertMirrored shares it).
func (s *Memory) insertMessageLocked(m Message) (bool, error) {
	k := [2]string{m.TenantID, m.MsgID}
	if old, ok := s.messages[k]; ok {
		if bytes.Equal(old.Env, m.Env) {
			return false, nil
		}
		return false, ErrConflict
	}
	c := m
	claimDefaults(&c, s.seatedLocked(m.TenantID))
	s.messages[k] = &c
	s.syncMessageIssueTagsLocked(m.TenantID, m.MsgID, m.Body, m.ReceivedAt) // spec 212 M2
	s.flowWriteLocked(m)
	if hoursPostOfMessage(m) && (m.MirrorOf == "" || m.MirrorOf == m.MsgID) { // spec 107 T005; a DM's channel copy writes none
		s.hoursPostLocked(m.TenantID, m.FromID, m.TaskID, m.ReceivedAt)
	}
	s.wake.notifyWUI(m.TenantID, m.MsgID) // spec 059 S3; listeners run on their own goroutines
	return true, nil
}

func (s *Memory) Enqueue(_ context.Context, tenant, msgID, toBox string, now, expires time.Time, maxPerBox int) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	k := [3]string{tenant, msgID, toBox}
	if _, ok := s.deliveries[k]; !ok {
		s.seq++
		s.deliveries[k] = &memDelivery{state: StateQueued, receivedAt: now, expiresAt: expires, seq: s.seq}
		defer s.wake.notify(tenant, toBox) // listeners run on their own goroutines
	}
	s.capLocked(tenant, toBox, maxPerBox)
	return nil
}

// capLocked expires the oldest queued rows of (tenant, box) beyond max.
func (s *Memory) capLocked(tenant, box string, max int) int {
	if max <= 0 {
		return 0
	}
	var q []*memDelivery
	for k, d := range s.deliveries {
		if k[0] == tenant && k[2] == box && d.state == StateQueued {
			q = append(q, d)
		}
	}
	if len(q) <= max {
		return 0
	}
	// receivedAt alone has ties (two rows queued in the same instant); older
	// breaks them on seq, unique per delivery, so this unstable sort.Slice
	// still picks the same rows to expire. Drop the seq tie-break and it would
	// not: making that stable is a separate, deliberate change.
	sort.Slice(q, func(i, j int) bool { return older(q[i], q[j]) })
	n := len(q) - max
	for _, d := range q[:n] {
		d.state = StateExpired
	}
	return n
}

func older(a, b *memDelivery) bool {
	if !a.receivedAt.Equal(b.receivedAt) {
		return a.receivedAt.Before(b.receivedAt)
	}
	return a.seq < b.seq
}

func (s *Memory) ClaimSent(_ context.Context, tenant, msgID, toBox string, now time.Time) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d, ok := s.deliveries[[3]string{tenant, msgID, toBox}]
	if !ok || d.state != StateQueued || !now.Before(d.expiresAt) {
		return false, nil
	}
	d.state, d.sentAt, d.acked = StateSent, now, true
	return true, nil
}

func (s *Memory) Unclaim(_ context.Context, tenant, msgID, toBox string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d, ok := s.deliveries[[3]string{tenant, msgID, toBox}]; ok && d.state == StateSent {
		d.state, d.acked = StateQueued, false
	}
	return nil
}

func (s *Memory) DeliveryState(_ context.Context, tenant, msgID, toBox string) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d, ok := s.deliveries[[3]string{tenant, msgID, toBox}]
	if !ok {
		return "", ErrNotFound
	}
	return d.state, nil
}

func (s *Memory) QueuedFor(_ context.Context, tenant, toBox string, now time.Time) ([]Queued, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	type row struct {
		d    *memDelivery
		env  []byte
		id   string
		task string
	}
	var rows []row
	for k, d := range s.deliveries {
		if k[0] == tenant && k[2] == toBox && d.state == StateQueued && now.Before(d.expiresAt) {
			if m, ok := s.messages[[2]string{tenant, k[1]}]; ok {
				rows = append(rows, row{d, m.Env, k[1], m.TaskID})
			}
		}
	}
	sort.Slice(rows, func(i, j int) bool { return older(rows[i].d, rows[j].d) })
	out := make([]Queued, len(rows))
	for i, r := range rows {
		out[i] = Queued{MsgID: r.id, Env: r.env, TaskID: r.task}
	}
	return out, nil
}

func (s *Memory) TaskEnvelopes(_ context.Context, tenant, taskID string) ([][]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var ms []*Message
	for k, m := range s.messages {
		if k[0] == tenant && m.TaskID == taskID {
			ms = append(ms, m)
		}
	}
	sort.Slice(ms, func(i, j int) bool {
		if !ms[i].TS.Equal(ms[j].TS) {
			return ms[i].TS.Before(ms[j].TS)
		}
		return ms[i].MsgID < ms[j].MsgID
	})
	out := make([][]byte, len(ms))
	for i, m := range ms {
		out[i] = m.Env
	}
	return out, nil
}

func (s *Memory) BoxTaskEnvelopes(ctx context.Context, tenant, taskID, box string, now time.Time) ([][]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var ms []*Message
	for k, m := range s.messages {
		if k[0] != tenant || m.TaskID != taskID || !m.ExpiresAt.After(now) || !s.dedicatedTailOKLocked(tenant, box, TailAgent(ctx), m) {
			continue
		}
		if _, got := s.deliveries[[3]string{tenant, m.MsgID, box}]; m.FromBox == box || m.ToBox == box || got || tailChannelOK(ctx, m.Channel) {
			ms = append(ms, m)
		}
	}
	sort.Slice(ms, func(i, j int) bool {
		if !ms[i].TS.Equal(ms[j].TS) {
			return ms[i].TS.Before(ms[j].TS)
		}
		return ms[i].MsgID < ms[j].MsgID
	})
	out := make([][]byte, len(ms))
	for i, m := range ms {
		out[i] = m.Env
	}
	return out, nil
}

func (s *Memory) Sweep(_ context.Context, now time.Time) (SweepResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var r SweepResult
	for _, d := range s.deliveries {
		if d.state == StateQueued && !now.Before(d.expiresAt) {
			d.state = StateExpired
			r.Expired++
		}
	}
	for k, m := range s.messages {
		if !now.Before(m.ExpiresAt) {
			delete(s.messages, k)
			s.dropMessageTagsLocked(k[0], []string{k[1]}) // rdb 0423's message_tags_drop
			for dk := range s.deliveries {
				if dk[0] == k[0] && dk[1] == k[1] {
					delete(s.deliveries, dk)
				}
			}
			r.Purged++
		}
	}
	s.flowSweepMarksLocked()
	return s.pruneCommittedLocked(now, r), nil
}

func (s *Memory) CountMessagesSince(_ context.Context, tenant string, since time.Time) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	n := 0
	for k, m := range s.messages {
		if k[0] == tenant && !m.ReceivedAt.Before(since) {
			n++
		}
	}
	return n, nil
}

func (s *Memory) HasMessage(_ context.Context, tenant, msgID string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	_, ok := s.messages[[2]string{tenant, msgID}]
	return ok, nil
}

func (s *Memory) HasTopicOrMessage(_ context.Context, tenant, id string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.messages[[2]string{tenant, id}]; ok {
		return true, nil
	}
	for k, m := range s.messages {
		if k[0] == tenant && m.TaskID == id {
			return true, nil
		}
	}
	return false, nil
}

func (s *Memory) MessageTimes(_ context.Context, tenant, msgID string) (time.Time, time.Time, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	m, ok := s.messages[[2]string{tenant, msgID}]
	if !ok {
		return time.Time{}, time.Time{}, ErrNotFound
	}
	return m.TS, m.ReceivedAt, nil
}

func (s *Memory) TopicChannel(_ context.Context, tenant, taskID string) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var root *Message
	for k, m := range s.messages {
		if k[0] != tenant || m.TaskID != taskID || m.IsParent != 1 {
			continue
		}
		if root == nil || m.ReceivedAt.Before(root.ReceivedAt) ||
			(m.ReceivedAt.Equal(root.ReceivedAt) && m.MsgID < root.MsgID) {
			root = m
		}
	}
	if root == nil {
		return "", nil
	}
	return root.Channel, nil
}

func (s *Memory) TaskFirstChannel(_ context.Context, tenant, taskID string) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var first *Message
	for k, m := range s.messages {
		if k[0] != tenant || m.TaskID != taskID {
			continue
		}
		if first == nil || m.ReceivedAt.Before(first.ReceivedAt) ||
			(m.ReceivedAt.Equal(first.ReceivedAt) && m.MsgID < first.MsgID) {
			first = m
		}
	}
	if first == nil {
		return "", nil
	}
	return first.Channel, nil
}

func (s *Memory) Close() {}

// ---- M4 seats (seats.go) ------------------------------------------------------

func (s *Memory) projectHeldLocked(tenant, projectID string) bool {
	if projectID == "" {
		return false
	}
	for id, t := range s.tenants {
		if id != tenant && t.ProjectID == projectID {
			return true
		}
	}
	return false
}

func (s *Memory) countBotsLocked(tenant string) int {
	n := 0
	for k, a := range s.roster {
		if k[0] != tenant {
			continue
		}
		for _, id := range a {
			if isBot(id) {
				n++
			}
		}
	}
	return n
}

func (s *Memory) CountMembers(_ context.Context, tenant string) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.hum.memberCount(tenant), nil
}

func (s *Memory) CountBots(_ context.Context, tenant string) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.countBotsLocked(tenant), nil
}

func (s *Memory) SetSeatCaps(_ context.Context, tenant string, users, bots int) error {
	if err := checkSeatCaps(users, bots); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	t, ok := s.tenants[tenant]
	if !ok {
		return ErrNotFound
	}
	t.SeatsUsers, t.SeatsBots = users, bots
	s.tenants[tenant] = t
	return nil
}

func (s *Memory) SetBuyStamp(_ context.Context, tenant, org, app, projectID string, boughtAt time.Time) error {
	if err := checkBuyStamp(org, app, projectID); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	t, ok := s.tenants[tenant]
	if !ok {
		return ErrNotFound
	}
	if s.projectHeldLocked(tenant, projectID) {
		return ErrConflict
	}
	t.Org, t.App, t.ProjectID, t.BoughtAt = org, app, projectID, boughtAt.UTC()
	s.tenants[tenant] = t
	return nil
}
