package wire

import "slices"

// Spec 195 (section 4.3, D4): box-side revoke frames and capability.
// A box announces CapRevoke in hello.Caps; the hub writes a TRevoke frame
// ({revoke_id, msg_ids[], task_ids[]}) only to a session whose hello announced
// it, and the box replies with TRevokeAck ({revoke_id}) once its local copies
// have been moved to revoked/<subdir>/.
const (
	// TRevoke is the hub telling a box to retract local copies of MsgIDs
	// (and any tasks in TaskIDs) under RevokeID.
	TRevoke = "revoke"

	// TRevokeAck is the box's acknowledgement that local copies for RevokeID
	// have been moved to revoked/<subdir>/. Fire and forget: no hub reply.
	TRevokeAck = "revoke_ack"

	// CapRevoke is the hello.Caps entry announced by a box client that handles
	// TRevoke frames and replies with TRevokeAck (spec 195 D4).
	CapRevoke = "revoke"
)

// HasCap reports whether caps announces cap.
func HasCap(caps []string, cap string) bool {
	return slices.Contains(caps, cap)
}

// RevokeFrame constructs a TRevoke wire.Frame for the hub to send to a box.
func RevokeFrame(revokeID string, msgIDs, taskIDs []string) Frame {
	return Frame{
		Type:     TRevoke,
		RevokeID: revokeID,
		MsgIDs:   msgIDs,
		TaskIDs:  taskIDs,
	}
}

// RevokeAckFrame constructs a TRevokeAck wire.Frame for a box to reply with.
func RevokeAckFrame(revokeID string) Frame {
	return Frame{
		Type:     TRevokeAck,
		RevokeID: revokeID,
	}
}
