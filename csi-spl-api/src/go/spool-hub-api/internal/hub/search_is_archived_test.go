package hub_test

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-7592 (owner HUM-10 msg 13965d7e): "/search wf-14 is:archived
// type:message" was a 400 "is: must be one of ...". is:archived and
// is:archive answer exactly as in:archive: the archived topic's messages,
// each marked archived. CONTROL: an archive-like unknown is: value is still a
// 400, and its detail names in:archive.
func TestSearchIsArchivedAPI(t *testing.T) {
	e := newEnv(t, func(o *hub.Options) {
		o.ViewDoor = hub.ViewDoorOff
		o.SearchRatePerMin = 1000
		o.Authorizer = rbac.Fixed(rbac.Developer)
	})
	ta, _ := e.tenant()
	now := time.Now().UTC().Truncate(time.Microsecond)
	card := putMsg(t, e.st, ta, uuidV4(), "tasks", "CLE-07", "box-a", "GRK-03", "wombatword plan", now.Add(-3*time.Minute), "")
	putMsg(t, e.st, ta, card.TaskID, "tasks", "GRK-03", "box-a", "CLE-07", "wombatword reply", now.Add(-2*time.Minute), "")
	if _, err := e.st.SetArchived(context.Background(), ta, card.MsgID, "HUM-1", now.Add(-30*time.Second), true); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"wombatword is:archived type:message", "is:archive wombatword type:message", "in:archive wombatword type:message"} {
		code, _, r, _ := searchGet(t, e, ta, q, "")
		rows := r.Groups["messages"].Results
		if code != http.StatusOK || len(rows) != 2 {
			t.Fatalf("%q: %d, %d messages, want 200 and the 2 archived: %+v", q, code, len(rows), r.Groups)
		}
		for _, row := range rows {
			if row["archived"] != true {
				t.Fatalf("%q: row not marked archived: %+v", q, row)
			}
		}
	}
	code, _, _, raw := searchGet(t, e, ta, "wombatword is:archve", "")
	if body := fmt.Sprint(raw); code != http.StatusBadRequest || !strings.Contains(body, "use in:archive") {
		t.Fatalf("CONTROL is:archve: %d %s, want 400 naming in:archive", code, body)
	}
}
