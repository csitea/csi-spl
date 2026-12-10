package wire

import (
	"encoding/json"
	"slices"
	"testing"
)

// Spec 195 4.3 (D4): Caps is optional on hello, so a pre-195 hello frame's
// canonical bytes and signature payload are unchanged when Caps is absent.
func TestHelloCapsOptional(t *testing.T) {
	old, err := Canonical(Frame{Type: THello, BoxID: "box-a", Nonce: "n", TS: "t", Role: RoleBox, Sig: "s"})
	if err != nil {
		t.Fatal(err)
	}
	if want := `{"box_id":"box-a","nonce":"n","role":"box","sig":"s","ts":"t","type":"hello"}`; string(old) != want {
		t.Fatalf("pre-195 hello\n got %s\nwant %s", old, want)
	}
	nw, err := Canonical(Frame{Type: THello, BoxID: "box-a", Nonce: "n", TS: "t", Role: RoleBox, Sig: "s", Caps: []string{CapRevoke}})
	if err != nil {
		t.Fatal(err)
	}
	if want := `{"box_id":"box-a","caps":["revoke"],"nonce":"n","role":"box","sig":"s","ts":"t","type":"hello"}`; string(nw) != want {
		t.Fatalf("195 hello\n got %s\nwant %s", nw, want)
	}
	var decoded Frame
	if err := json.Unmarshal(nw, &decoded); err != nil {
		t.Fatal(err)
	}
	if !HasCap(decoded.Caps, CapRevoke) {
		t.Fatalf("decoded hello Caps = %v, want %q", decoded.Caps, CapRevoke)
	}
	if HasCap(nil, CapRevoke) || HasCap([]string{"other"}, CapRevoke) {
		t.Fatal("HasCap reported CapRevoke when absent")
	}
}

// Spec 195 4.3: TRevoke carries revoke_id, msg_ids[], task_ids[]; TRevokeAck
// carries revoke_id alone.
func TestRevokeFramesRoundTrip(t *testing.T) {
	rev := RevokeFrame("rev-1", []string{"m-1", "m-2"}, []string{"t-1"})
	raw, err := Canonical(rev)
	if err != nil {
		t.Fatal(err)
	}
	wantRev := `{"msg_ids":["m-1","m-2"],"revoke_id":"rev-1","task_ids":["t-1"],"type":"revoke"}`
	if string(raw) != wantRev {
		t.Fatalf("revoke frame\n got %s\nwant %s", raw, wantRev)
	}
	var gotRev Frame
	if err := json.Unmarshal(raw, &gotRev); err != nil {
		t.Fatal(err)
	}
	if gotRev.Type != TRevoke || gotRev.RevokeID != "rev-1" ||
		!slices.Equal(gotRev.MsgIDs, []string{"m-1", "m-2"}) ||
		!slices.Equal(gotRev.TaskIDs, []string{"t-1"}) {
		t.Fatalf("decoded revoke = %+v", gotRev)
	}

	ack := RevokeAckFrame("rev-1")
	rawAck, err := Canonical(ack)
	if err != nil {
		t.Fatal(err)
	}
	wantAck := `{"revoke_id":"rev-1","type":"revoke_ack"}`
	if string(rawAck) != wantAck {
		t.Fatalf("revoke_ack frame\n got %s\nwant %s", rawAck, wantAck)
	}
	var gotAck Frame
	if err := json.Unmarshal(rawAck, &gotAck); err != nil {
		t.Fatal(err)
	}
	if gotAck.Type != TRevokeAck || gotAck.RevokeID != "rev-1" {
		t.Fatalf("decoded revoke_ack = %+v", gotAck)
	}
}
