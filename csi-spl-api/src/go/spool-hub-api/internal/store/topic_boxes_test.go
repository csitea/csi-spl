package store

import (
	"context"
	"reflect"
	"strings"
	"testing"
	"time"
)

// TopicsBoxes on both stores: every live line's boxes, distinct and sorted,
// "" left out; First only of the lines at the given time; an upper-case id
// reads as its lower case; a non-UUID id and a task with no line have no key.
func TestTopicsBoxes(t *testing.T) {
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, now := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
			tid := newTenant(t, st)
			a, b, none := uuid4(), uuid4(), uuid4()
			for i, l := range [][3]string{{a, "box-z", "box-z"}, {a, "box-y", ""}, {a, "box-z", "box-b"}, {b, "", ""}} {
				at := now.Add(time.Duration(i) * time.Second)
				m := Message{TenantID: tid, MsgID: uuid4(), TaskID: l[0], Channel: "general", FromBox: l[1], FromID: "c-1", ToBox: l[2],
					ToID: "c-2", Kind: "note", Body: "x", Files: []byte("[]"), Msg: []byte(`{"body":"x"}`), Env: []byte(`{}`),
					TS: at, ReceivedAt: at, ExpiresAt: at.Add(time.Hour)}
				if _, err := st.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
			}
			got, err := st.(TopicBoxesReader).TopicsBoxes(ctx, tid, map[string]time.Time{strings.ToUpper(a): now, b: now,
				none: now, "not-a-uuid": now}, now)
			want := map[string]TopicBoxes{a: {All: []string{"box-b", "box-y", "box-z"}, First: []string{"box-z"}}, b: {}}
			if err != nil || len(got) != 2 || !reflect.DeepEqual(got[a], want[a]) || len(got[b].All)+len(got[b].First) != 0 {
				t.Fatalf("got %#v %v, want %#v", got, err, want)
			}
		})
	}
}
