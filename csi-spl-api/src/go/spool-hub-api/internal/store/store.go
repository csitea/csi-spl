// Package store is the hub's durable state (specs/003 data-model.md): tenants,
// box pins, the roster, messages and the delivery queue. Two drivers implement
// one interface: Memory (unit tests) and Postgres (production), whose queries
// match the DDL in csi-spl-rdb/src/sql/postgres/spool-hub/. Every call is
// tenant-scoped (FR-015). Nothing here ever holds a private key.
package store

import (
	"context"
	"crypto/ed25519"
	"errors"
	"fmt"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
)

// ErrNotFound is returned for an absent tenant, pin or message.
var ErrNotFound = errors.New("not found")

// ErrConflict is returned for a pin with a different key (without force), a
// tenant re-created with a different root key, or a msg_id re-used with a
// different canonical envelope (FR-010).
var ErrConflict = errors.New("conflict")

// ErrKeyLive is the ErrConflict of a pin whose key is already live on another
// box, in this workspace or another (spec 108 3.2, 3.5 "at pin"). It never
// says which workspace holds the key.
var ErrKeyLive = fmt.Errorf("%w: key live on another box", ErrConflict)

// ErrStale is returned for a tenant-root-signed pin op whose ts is not later
// than the last op that changed the pin: a replay (004 pin-semantics §5).
var ErrStale = errors.New("stale pin op")

// Delivery states the hub persists (deliveries.state). The send-result values
// "local" and "pending" never reach the hub (data-model.md §2a).
const (
	StateQueued  = "queued"
	StateSent    = "sent"
	StateExpired = "expired"
)

// ErrSeatQuota refuses a NEW M4 seat over the tenant's cap (009 D-3): a new
// membership in Admit, or a roster replace that adds an agent in SetRoster.
// Nothing was written. HTTP 402, token quota (003 error-envelope).
var ErrSeatQuota = errors.New("seat quota")

// Tenant is one renter (006). Only the root PUBLIC key is kept. Message,
// pin and byte quotas are the plan's (cnf), not per-row columns (006 FR-008,
// OQ-006-1); the M4 seat caps are per tenant because they are bought
// (rdb 0012, 009 D-2).
type Tenant struct {
	ID            string
	RootPubKey    ed25519.PublicKey
	BillingStatus string
	PlanID        string
	// M4 buy-time identity (009 FR-004); "" / zero = NULL. Hosted M2 leaves
	// ProjectID empty.
	Org       string
	App       string
	ProjectID string
	BoughtAt  time.Time
	// M4 paid seats; 0 = M4 off (unlimited) for that kind.
	SeatsUsers int
	SeatsBots  int
	// Shown in the WUI tenant drop box. Empty means the tenant id.
	DisplayName string
	// Place in the tenant drop box (rdb 0049): 1 first. 0 = unset, drawn
	// after every set one.
	SortOrder int
	// TopicArchivePolicy is "Who can archive topics" (rdb 0093, CLE-77819):
	// "" = unset = everyone, else an ArchivePolicy* value. It rides the cached
	// tenant row so archive and /v1/view/me read it with no extra round trip.
	TopicArchivePolicy string
	// SuspendedAt / ArchivedAt (rdb 0115, spec 074): set by the operator
	// workspace. Zero = live. A suspended workspace's doors answer 403
	// workspace_suspended; archived = soft-deleted (also suspended).
	SuspendedAt time.Time
	ArchivedAt  time.Time
	// Settings is the stored part of rdb 0136 tenants.settings (spec 098),
	// decoded once per cache fill. Read-only; read a key with
	// Settings.Bool/Int/String, which fall back to the registered default.
	Settings TenantSettingValues
	// FleetSeatingOff is read by CreateTenant only (spec 158 4.2.1, rdb
	// 0230): the zero value creates the workspace with fleet_seating true,
	// true creates it off. Every create path (the operator route, `spool
	// hub-tenant`, the demo) inserts through CreateTenant, so the default
	// lives here once. After the create only the operator writes the switch.
	FleetSeatingOff bool
}

func normalizeTenant(t *Tenant) error {
	if len(t.RootPubKey) != ed25519.PublicKeySize {
		return fmt.Errorf("root pubkey must be %d bytes (private key is never stored)", ed25519.PublicKeySize)
	}
	if t.BillingStatus == "" {
		t.BillingStatus = billing.StatusInternal
	}
	if !billing.ValidStatus(t.BillingStatus) {
		return fmt.Errorf("billing_status %q is not a tenants.billing_status value", t.BillingStatus)
	}
	if t.PlanID == "" {
		t.PlanID = "default"
	}
	if t.Org != "" || t.App != "" || t.ProjectID != "" || !t.BoughtAt.IsZero() {
		if err := checkBuyStamp(t.Org, t.App, t.ProjectID); err != nil {
			return err
		}
	}
	return checkSeatCaps(t.SeatsUsers, t.SeatsBots)
}

// Pin is one pinned box public key.
type Pin struct {
	BoxID  string
	PubKey ed25519.PublicKey
}

// Message is one stored envelope plus the columns derived from its inner v:1.
type Message struct {
	TenantID string
	MsgID    string
	TaskID   string
	Channel  string // "" = NULL = a DM (channels-v1 §0); normalized (general → lobby)
	// ParentTaskID is the hub-envelope parent task ("" = NULL = a root topic).
	ParentTaskID string
	// IsParent is the browser's panel flag (rdb 0034, 0035). 0 is a reply
	// written while the topics pane was open; the middle pane never shows it.
	// 1 is every other message, including a box or agent send.
	IsParent   int
	TS         time.Time
	FromBox    string
	FromID     string
	ToBox      string
	ToID       string
	Kind       string
	Body       string
	Files      []byte // v:1 files[] JSON
	Msg        []byte // full inner v:1 JSON
	EnvSig     string
	Env        []byte // canonical envelope bytes, forwarded unchanged
	ReceivedAt time.Time
	ExpiresAt  time.Time
	// The latest edit (specs/032, rdb 0026); zero / "" = never edited. The
	// insert path never sets them: a message is born unedited, and only
	// MessageEdits.ApplyEdit ever writes them.
	EditedAt time.Time
	EditedBy string
	// TypedBy is the HUM-* the hub VERIFIED typed this line at the agent's
	// terminal (rdb 0040, specs/036 FR-010); "" = NULL = the agent wrote it.
	// Hub metadata: never in the signed envelope, never in a frame to a box.
	TypedBy string
	// The latest kind change (SPL-952, rdb 0060); zero / "" = never changed.
	// Kind above is then the CURRENT kind, and the envelope keeps the kind it
	// was sent with.
	KindSetAt time.Time
	KindSetBy string
	// SPL-983 (rdb 0065): the soft-delete flag on a topic card; zero / ""
	// = not archived. Only TopicArchive.SetArchived writes them.
	ArchivedAt time.Time
	ArchivedBy string
	// SPL-1024 (rdb 0069): where the row was moved from; zero = at home.
	// Only Moves.MoveTopic / MoveMessage write it.
	Move MoveMark
	// Spec 068 (rdb 0110): the peer claim. The insert path never takes them
	// from the writer: Responsible (<id>@<box>) and NeedsPeer are set at
	// insert (claimDefaults, the 0110 trigger), the rest only by
	// MessageClaims. The Postgres message reads do not scan them.
	Responsible    string
	LockedUntil    time.Time
	ResponsibleGen int64
	ClaimN         int
	HandledAt      time.Time
	HandledHow     string
	NotBy          []string
	NeedsPeer      bool
	// Spec 093 (rdb 0132): the two-phase claim (round, accept) on the same
	// row; only MessageClaims writes it.
	Round ClaimRound
	// Spec 067 (rdb 0112): RefTaskID is the channel topic a DM is about,
	// MirrorOf the DM msg_id a channel copy was made from; "" = NULL. The
	// insert path stores what the writer set; the hub sets them from L4 on.
	RefTaskID string
	MirrorOf  string
	// CopiedFrom is the source msg_id of a spec 169 copy (rdb 0250); "" = not a copy.
	CopiedFrom string
	// NoteToSelf is messages.note_to_self (rdb 0278, spec 042 "Note to
	// self"): a person's post whose only @mention is its author. The hub sets
	// it at the browser send; no agent delivery is built for it.
	NoteToSelf bool
	// LoopID is messages.loop_id (rdb 0301, spec 182 5.2): the loop a loop
	// prompt message was fired by, "" = NULL = any other row. Such a row is
	// delivered to its agent and kept, but no view, topic head or fallback
	// read shows it, to any viewer.
	LoopID string
	// McID is messages.mc_id (rdb 0321, spec 186 7.1.3): the client-minted
	// multicast id every copy of one multicast shares, "" = NULL = any other
	// row. Hub metadata: never in the v:1 object, a view row or a frame.
	McID string
	// FwdOf is messages.fwd_of (rdb 0335, spec 185 7.1.2): the ROOT msg_id a
	// forward copies (the source's own fwd_of when it is itself a forward),
	// "" = NULL = not a forward. Hub metadata, as McID: never in the v:1
	// object, a view row or a frame (Q1).
	FwdOf string
}

// parentBit keeps is_parent inside the column check (0 or 1).
func parentBit(n int) int {
	if n == 1 {
		return 1
	}
	return 0
}

// Queued is one queued delivery ready to push to a box.
type Queued struct {
	MsgID string
	Env   []byte
	// LastAgent is only set by ReescalatablePosts (SPL-1225 miss fix): the
	// agent the last escalation attempt went to, so the re-escalation rotates
	// PAST it. "" for every other producer.
	LastAgent string
	// TaskID is messages.task_id: the topic the row lives in now. Empty when
	// the producer did not read the column. A
	// merge rewrites this column and leaves the signed envelope on the
	// pre-move task, so a fallback that delivers the envelope unchanged
	// writes the abandoned topic into the responder's inbox (prd t1
	// 139c58c8).
	TaskID string
}

// SweepResult counts what a retention sweep changed.
type SweepResult struct {
	Expired int // queued deliveries marked expired (TTL or per-box cap)
	Purged  int // messages deleted past retention
	Pruned  int // committed deliveries deleted past CommittedRetention (spec 059 S4)
}

// Store is the hub's persistence contract.
type Store interface {
	// CreateTenant is idempotent: the same root key is a no-op, a different one
	// is ErrConflict. A purged workspace's id is ErrConflict too: its invoices
	// outlive the purge (rdb 0322), so the id is never re-created.
	CreateTenant(ctx context.Context, t Tenant) error
	GetTenant(ctx context.Context, tenantID string) (Tenant, error)
	// SetBillingStatus writes tenants.billing_status (payment.md mapping).
	SetBillingStatus(ctx context.Context, tenantID, status string) error

	// PutPin pins box's key (004 contracts/pin-semantics.md §2). The same key on
	// an active pin is a no-op with no write. A different key, or any key on a
	// revoked pin, is ErrConflict unless force. A state change needs opTS (the
	// signed client ts) later than the pin's last op, else ErrStale.
	PutPin(ctx context.Context, tenantID, boxID string, pub ed25519.PublicKey, force bool, opTS, now time.Time) error
	// RevokePin revokes an active pin (ErrStale as for PutPin). Revoking an
	// already revoked pin is a no-op; an absent pin is ErrNotFound.
	RevokePin(ctx context.Context, tenantID, boxID string, opTS, now time.Time) error
	// GetPin returns an active pin, or ErrNotFound when absent or revoked.
	GetPin(ctx context.Context, tenantID, boxID string) (ed25519.PublicKey, error)
	ListPins(ctx context.Context, tenantID string) ([]Pin, error)
	// PinHistoryKeys returns every key this workspace ever pinned for the box,
	// each once (pins_history; a channel move does not carry it, spec 169).
	PinHistoryKeys(ctx context.Context, tenantID, boxID string) ([]ed25519.PublicKey, error)

	// TouchBox records a verified hello (creates the boxes row).
	TouchBox(ctx context.Context, tenantID, boxID string, now time.Time) error
	// SetRoster replaces box's announced agent set.
	SetRoster(ctx context.Context, tenantID, boxID string, agents []string, now time.Time) error
	// Roster returns box_id → sorted agent ids for the tenant.
	Roster(ctx context.Context, tenantID string) (map[string][]string, error)

	// InsertMessage stores m idempotently on (tenant, msg_id): inserted=false
	// with nil error for an identical envelope; ErrConflict for a different one.
	InsertMessage(ctx context.Context, m Message) (inserted bool, err error)
	// Enqueue creates the delivery row (state queued) if absent, then marks the
	// oldest queued rows of to_box beyond maxPerBox as expired.
	Enqueue(ctx context.Context, tenantID, msgID, toBox string, now, expiresAt time.Time, maxPerBox int) error
	// ClaimSent moves a queued, unexpired delivery to sent. claimed=false when it
	// was not queued (already sent, expired, or absent) — the caller must not push.
	ClaimSent(ctx context.Context, tenantID, msgID, toBox string, now time.Time) (claimed bool, err error)
	// Unclaim returns a sent delivery to queued after a failed push.
	Unclaim(ctx context.Context, tenantID, msgID, toBox string) error
	// DeliveryState returns the delivery row's state (ErrNotFound if none).
	DeliveryState(ctx context.Context, tenantID, msgID, toBox string) (string, error)
	// QueuedFor returns to_box's queued, unexpired deliveries, oldest first.
	QueuedFor(ctx context.Context, tenantID, toBox string, now time.Time) ([]Queued, error)
	// TaskEnvelopes returns the stored envelopes of a task, oldest first.
	TaskEnvelopes(ctx context.Context, tenantID, taskID string) ([][]byte, error)
	// BoxTaskEnvelopes is TaskEnvelopes as box may read it (the WS tail,
	// CLE-34986): only unexpired envelopes the box sent (from_box), was
	// addressed (to_box) or was delivered (a deliveries row) - what it
	// already holds. A task with none of those reads as an empty tail, the
	// same answer as an unknown task_id. SPL-7917: a ctx from
	// WithTailChannel also opens the task's rows posted in that channel
	// (tail_channel.go); the private-scope rule still applies to every row.
	BoxTaskEnvelopes(ctx context.Context, tenantID, taskID, box string, now time.Time) ([][]byte, error)

	// Read-only viewer queries (view.go, contracts/view-v1.md). They never write.
	ViewBoxes(ctx context.Context, tenantID string) ([]ViewBox, error)
	ViewTopics(ctx context.Context, tenantID string, q TopicQuery) ([]TopicRow, error)
	ViewTopic(ctx context.Context, tenantID string, q TopicMsgQuery) ([]ViewMsg, error)
	ViewChannels(ctx context.Context, tenantID string, now time.Time) ([]ChannelRow, error)

	// Sweep expires queued deliveries past TTL and deletes messages past retention.
	Sweep(ctx context.Context, now time.Time) (SweepResult, error)

	// CountMessagesSince is messages received at or after since (month quota).
	CountMessagesSince(ctx context.Context, tenantID string, since time.Time) (int, error)
	// HasMessage reports whether (tenant, msg_id) is already stored (idempotent send).
	HasMessage(ctx context.Context, tenantID, msgID string) (bool, error)
	// HasTopicOrMessage reports whether id is a stored topic (task_id) or
	// message (msg_id) of the tenant: an old link's uuid (SPL-959 locate).
	HasTopicOrMessage(ctx context.Context, tenantID, id string) (bool, error)
	// MessageTimes returns a stored message's ts and received_at (ErrNotFound
	// if none): a hub-built resend reuses them so it re-acks, not conflicts.
	MessageTimes(ctx context.Context, tenantID, msgID string) (ts, receivedAt time.Time, err error)
	// MulticastAuthor is the from_id of a stored copy of multicast mcID
	// (spec 186 7.1.1, multicast.go), ErrNotFound when no message carries it.
	MulticastAuthor(ctx context.Context, tenantID, mcID string) (string, error)
	// MulticastCopies is the msg_ids of every stored copy of mcID, sorted.
	MulticastCopies(ctx context.Context, tenantID, mcID string) ([]string, error)
	// TopicChannel is the channel of a task's topic root - its earliest
	// is_parent 1 row - or "" when the root is a DM or not stored.
	TopicChannel(ctx context.Context, tenantID, taskID string) (string, error)
	// TaskFirstChannel is the channel of a task's earliest row of ANY level
	// (is_parent 0 or 1), or "" when it has none or that row is a DM. Unlike
	// TopicChannel it does not require an is_parent 1 root, so a channel topic
	// whose opening card is missing (its oldest row is a reply) is still known
	// to be channel-rooted - the reply-level test hub.boxLevel makes.
	TaskFirstChannel(ctx context.Context, tenantID, taskID string) (string, error)

	// Editing a sent message and its append-only revision register (specs/032).
	MessageEdits
	MessageKinds

	// Archive / delete a topic card (specs/041, rdb 0065).
	TopicArchive

	// One fleet-wide lease per role across machines (rdb 0094, CLE-77911).
	FleetLeases

	// The fleet-wide lane map: who owns what, across machines (rdb 0096, CLE-77920).
	FleetLanes

	// Asks to the orchestrator, tracked until closed (rdb 0097, CLE-77929).
	FleetAsks

	// The peer claim on a message (rdb 0110, spec 068 4.1).
	MessageClaims

	// Legacy agent id -> new id, written once (rdb 0101, spec 061).
	AgentAliases

	// Move a topic to a channel, a message to a topic (specs/045, rdb 0069).
	Moves

	// Merge a whole topic into another topic (topic_merge.go, 714c7028): the
	// move columns carry the home, so no schema of its own.
	TopicMerge

	// Promote a thread message to a topic of its own (topic_promote.go,
	// 8f588edd): the inverse of a merge, on the same move columns.
	TopicPromote

	// Emoji reactions on a stored message (rdb 0037). The message may be
	// is_parent 0 or 1; the reaction does not care which.
	MessageReactions

	// Channels, subscriptions and channel stats (channels.go, channels-v1).
	Channels

	// Which HUMANS may read a channel, and the read door's topic lookup
	// (channel_humans.go, rdb 0028).
	ChannelHumans

	// The same door on a stored attachment (file_door.go, rdb 0028 + 0029).
	FileDoor

	// Taking an attachment off the rows that carry it (file_detach.go, SPL-1560).
	FileDetacher

	// M2 checkouts and payment events (payments.go, checkout-v1).
	Payments

	// M4 seat caps, occupancy counts and the buy stamp (seats.go, 009).
	Seats

	// Per-tenant host provisioning status (tenant_hosts.go, rdb 0015).
	TenantHosts

	// The boxes a channel is pinned to; nil = unpinned (channel_box_pins.go,
	// rdb 0246, spec 164 3.4).
	ChannelBoxPins

	// The boxes a discussion is pinned to; nil = its channel's pins
	// (topic_box_pins.go, rdb 0448, spec 164 11.2).
	TopicBoxPins

	Close()
}
