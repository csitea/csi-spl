package hub

import (
	"encoding/json"
	"reflect"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestWUIMessageFrame pins the `message` frame fanoutWUI writes for a
// stored row: the four fixed keys always, each optional key only when it
// holds a value, and responsible derived the way the insert does.
func TestWUIMessageFrame(t *testing.T) {
	at := time.Date(2026, 12, 20, 9, 30, 0, 5, time.FixedZone("x", 3600))
	env := json.RawMessage(`{"msg":{}}`)
	base := func(extra map[string]any) map[string]any {
		f := map[string]any{"type": "message", "task_id": "t1",
			"received_at": "2026-12-20T08:30:00.000000005Z", "env": env, "is_parent": 1}
		for k, v := range extra {
			f[k] = v
		}
		return f
	}
	cases := []struct {
		name   string
		row    store.Message
		parent string
		want   map[string]any
	}{
		{"bare row: fixed keys only, a human recipient has no responsible seat",
			store.Message{TaskID: "t1", ReceivedAt: at, IsParent: 1, ToID: "HUM-1", ToBox: "box-wui"},
			"", base(nil)},
		{"every optional key set",
			store.Message{TaskID: "t1", ReceivedAt: at, IsParent: 1, Channel: "general",
				TypedBy: "HUM-2", NoteToSelf: true, Responsible: "c-001@sat",
				RefTaskID: "r1", MirrorOf: "m1"},
			"p1", base(map[string]any{"channel": "general", "parent_task_id": "p1",
				"typed_by": "HUM-2", "note_to_self": true, "responsible": "c-001@sat",
				"ref_task_id": "r1", "mirror_of": "m1"})},
		{"responsible derived from an agent recipient when the row has none",
			store.Message{TaskID: "t1", ReceivedAt: at, IsParent: 1, ToID: "c-002", ToBox: "sat"},
			"", base(map[string]any{"responsible": "c-002@sat"})},
		{"is_parent 0 is kept, not dropped",
			store.Message{TaskID: "t1", ReceivedAt: at, IsParent: 0},
			"", base(map[string]any{"is_parent": 0})},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := wuiMessageFrame(tc.row, env, tc.parent); !reflect.DeepEqual(got, tc.want) {
				t.Errorf("wuiMessageFrame:\n got %#v\nwant %#v", got, tc.want)
			}
		})
	}
}
