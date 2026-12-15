package wire

// The Auth Replicator (SPL-7854, spec 058 "Auth Replicator", rdb 0386): a
// trusted box fetches the workspace's Claude Code sign-in from the hub, and
// the source box publishes each new one. Each op is a lane frame on a
// one-shot role=cli session signed by the box's own key (`spool
// auth-replica ...`), so the hub knows the box from its pinned key and the
// workspace from the hello; a frame cannot name another box.
//
//	auth_replica_recipients {kind}  -> AuthReplicaRecipients   (a live trusted box)
//	auth_replica_enroll     AuthReplicaEnroll -> {state}       (a live trusted box)
//	auth_replica_put        AuthReplicaPut -> {kind, published_at} (a live trusted box)
//	auth_replica_get        {kind}  -> AuthReplicaSealedCopy   (a live trusted box)
//
// The sign-in itself never crosses the wire in the clear: the publishing box
// seals it with age to the recipients the hub listed (every other live
// trusted box's desk recipient, pins.box_x25519), and only a box whose desk
// key is one of them opens it. Both ways (owner HUM-10 msg 57d3813f): the
// source publishes each renewal, a replica only a renewal of the same
// account. Refusal tokens: untrusted, revoked, repinned, stale_key, no_blob,
// own_copy, other_account, not_newer, recipients_changed, bad_frame.

// The lane ops of the Auth Replicator.
const (
	AuthReplicaOpRecipients = "auth_replica_recipients"
	AuthReplicaOpEnroll     = "auth_replica_enroll"
	AuthReplicaOpPut        = "auth_replica_put"
	AuthReplicaOpGet        = "auth_replica_get"
)

// AuthReplicaEnroll is the lane of auth_replica_enroll: the box's own desk
// recipient (public). The box is the session's, never named here.
type AuthReplicaEnroll struct {
	Recipient string `json:"recipient"`
}

// AuthReplicaRecipient is one trusted replica's desk recipient.
type AuthReplicaRecipient struct {
	Box       string `json:"box"`
	Recipient string `json:"recipient"`
}

// AuthReplicaRecipients answers auth_replica_recipients: the replicas to
// seal to (by box), the ones with no desk recipient (they must enroll), and
// the recipients the stored copy is sealed to (nil = none stored).
type AuthReplicaRecipients struct {
	Kind       string                 `json:"kind"`
	Recipients []AuthReplicaRecipient `json:"recipients"`
	Unenrolled []string               `json:"unenrolled"`
	SealedTo   []string               `json:"sealed_to"`
	ExpiresAt  string                 `json:"expires_at,omitempty"` // RFC 3339, the stored copy's
	// AccountLabel and PublishedBy are the stored copy's ("" = none stored):
	// a box skips a publish the hub already holds newer or equal.
	AccountLabel string `json:"account_label,omitempty"`
	PublishedBy  string `json:"published_by,omitempty"`
}

// AuthReplicaPut is the lane of auth_replica_put.
type AuthReplicaPut struct {
	Kind         string   `json:"kind"`
	Sealed       string   `json:"sealed"`     // age, ASCII armor
	Recipients   []string `json:"recipients"` // the age recipients it is sealed to
	AccountLabel string   `json:"account_label"`
	ExpiresAt    string   `json:"expires_at"` // RFC 3339
}

// AuthReplicaSealedCopy answers auth_replica_get.
type AuthReplicaSealedCopy struct {
	Kind         string `json:"kind"`
	Sealed       string `json:"sealed"`
	AccountLabel string `json:"account_label"`
	ExpiresAt    string `json:"expires_at"`
	PublishedAt  string `json:"published_at"`
}
