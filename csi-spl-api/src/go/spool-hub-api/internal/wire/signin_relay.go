package wire

// The web-UI sign-in relay to a CLI's terminal login on a private
// workspace's VM (spec 181 row B11, gap G11; owner Q-5, Q-14 A; spec 159
// 4.3). The hub writes a signin_relay frame on the VM's role=box socket,
// MsgID = the relay id, Lane = one SigninRelayLane; the box answers with
// signin_relay_out frames, MsgID the same relay id, Lane = one
// SigninRelayOutLane. Only a socket whose hello carried FeatureSigninRelay
// is ever written one.
//
// The person's input (the code they paste back) never travels in the
// clear past the hub's request handler: Sealed is age-encrypted to the
// box's desk recipient (the pin's X25519 key, rdb 0235), so no NOTIFY
// payload, frame or table holds it, and no log line names it.

// TSigninRelay is the hub asking the box to start, feed or end one sign-in.
const TSigninRelay = "signin_relay"

// TSigninRelayOut is the box's report on one sign-in: the vendor URL to show
// the person, and how far it got.
const TSigninRelayOut = "signin_relay_out"

// FeatureSigninRelay is the hello feature of a box client that runs
// signin_relay frames (a private VM's sidecar with SPOOL_SIGNIN_RELAY_CMD).
const FeatureSigninRelay = "signin_relay"

// The ops of a SigninRelayLane.
const (
	SigninOpStart = "start" // start the CLI's own terminal login for Kind
	SigninOpInput = "input" // type the sealed input into it, then Enter
	SigninOpEnd   = "end"   // end the login session (cancel)
	// spec 192 row L2: the box's do_spl_ws_signin_relay ops (row L3).
	SigninOpLogout = "out"    // the CLI's own logout as the workspace's user
	SigninOpRenew  = "renew"  // a login to the same account (other_account if not)
	SigninOpStatus = "status" // one non-secret status line, no session
	SigninOpCopy   = "copy"   // copy the login to Peers (row L8), else no_copy
)

// SigninRelayOps are the ops a hub may send.
var SigninRelayOps = []string{SigninOpStart, SigninOpInput, SigninOpEnd, SigninOpLogout, SigninOpRenew, SigninOpStatus, SigninOpCopy}

// The states a SigninRelayOutLane may report.
const (
	SigninStateURL       = "url"        // the login printed its vendor URL (URL set)
	SigninStateDelivered = "delivered"  // the input was typed into the login
	SigninStateSignedIn  = "signed_in"  // the CLI holds a sign-in now
	SigninStateFailed    = "failed"     // the login refused or died (Reason set)
	SigninStateEnded     = "ended"      // the login session is gone
	SigninStateSignedOut = "signed_out" // the logout ran (spec 192 L2)
	SigninStateStatus    = "status"     // a status answer (Status set)
	SigninStateCopied    = "copied"     // the copy ran (Peers = the boxes it reached)
)

// SigninRelayStates are the states a box may report.
var SigninRelayStates = []string{SigninStateURL, SigninStateDelivered, SigninStateSignedIn, SigninStateFailed, SigninStateEnded,
	SigninStateSignedOut, SigninStateStatus, SigninStateCopied}

// SigninRelayLane is the Lane of a TSigninRelay frame. ID is unique per
// frame, so a box that gets one frame twice (a socket roll, two hub
// instances) runs it once.
type SigninRelayLane struct {
	ID     string `json:"id"`
	Op     string `json:"op"`
	Kind   string `json:"kind"`
	Sealed string `json:"sealed,omitempty"` // input only: base64 age ciphertext of SigninRelaySealed
	// Peers, copy only: the boxes to copy to, each a hub-verified enrolled
	// pin of the workspace (spec 192 R5); the box copies to no other.
	Peers []string `json:"peers,omitempty"`
}

// SigninRelaySealed is the plaintext inside SigninRelayLane.Sealed: the
// relay id binds it to one sign-in, so a box never types it into another.
type SigninRelaySealed struct {
	Relay string `json:"relay"`
	Input string `json:"input"`
}

// SigninRelayOutLane is the Lane of a TSigninRelayOut frame. Reason is a
// short machine word, never the CLI's own output. The spec 192 L2 fields
// carry no secret: Account is a label acct-<8 hex>, Peers box ids, Status
// the box's status line.
type SigninRelayOutLane struct {
	State  string `json:"state"`
	URL    string `json:"url,omitempty"`
	Reason string `json:"reason,omitempty"`
	// Account is the login's label after it (signed_in, status).
	Account string `json:"account,omitempty"`
	// Peers are the boxes a copy reached (copied).
	Peers []string `json:"peers,omitempty"`
	// Status is a status answer's line (status).
	Status *VendorLogin `json:"status,omitempty"`
}

// VendorLogin is one kind's login on one box, with no secret (spec 192
// 5.3): signed in or not, the account label, the plan the CLI's own status
// names, the access expiry, the weekly limit, whether its login can be
// relayed, and the boxes its peer path reaches (SPOOL_LOGIN_PEERS). The hub
// keeps it as a box fact (BoxHost.VendorLogins), cleaned.
type VendorLogin struct {
	SignedIn    string   `json:"signed_in,omitempty"`    // yes, no, expired, limited
	Account     string   `json:"account,omitempty"`      // acct-<8 hex>
	Plan        string   `json:"plan,omitempty"`         // a short word, e.g. max
	ExpiresAt   string   `json:"expires_at,omitempty"`   // RFC3339
	WeeklyPct   *int     `json:"weekly_pct,omitempty"`   // 0..100
	WeeklyReset string   `json:"weekly_reset,omitempty"` // RFC3339
	Relayable   string   `json:"relayable,omitempty"`    // yes, no_relay
	Peers       []string `json:"peers,omitempty"`        // box ids
}
